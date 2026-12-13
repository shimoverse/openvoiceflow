import Foundation

/// Opt-out anonymous usage sharing + leaderboard.
///
/// On by default (Settings ▸ Privacy ▸ "Share anonymous usage & leaderboard
/// rank"), turning it off stops every network call this file makes. What's
/// sent is a handful of aggregate counters this app already shows on the
/// Home pane — total words, minutes saved, streak, which features are in
/// use — tagged with a random device ID and a display name the user can
/// change — plus aggregate counters for which panes and features get used
/// (`UsageCounters`: a fixed set of names and totals, no text, no timestamps).
/// Never dictation text, snippets, dictionary entries, or the Know-Me profile.
/// The one free-text field this file ever sends is the comment box on the
/// satisfaction card (`submitCsat`), and only when the person presses Send.
/// See the Analytics & leaderboard section of the privacy docs for the exact
/// wire format.

// MARK: - Identity

struct AnalyticsIdentity: Codable, Equatable {
    var deviceId: String
    var displayName: String
}

@MainActor
final class AnalyticsIdentityStore: ObservableObject {
    static let fileName = "analytics_identity.json"

    private var file: AppSupport.GuardedFile
    var storageFailed: Bool { file.failed }
    @Published var identity: AnalyticsIdentity { didSet { file.save(identity) } }

    init(directory: URL = AppSupport.dir) {
        var file = AppSupport.GuardedFile(url: directory.appending(path: Self.fileName))
        let loaded = file.load(AnalyticsIdentity.self)
        self.file = file
        if var saved = loaded {
            let compactName = LeaderboardAlias.compactLegacyDefault(saved.displayName)
            if compactName != saved.displayName {
                saved.displayName = compactName
            }
            identity = saved
        } else {
            identity = AnalyticsIdentityStore.makeIdentity()
        }
        // Property observers don't fire inside init, so without this a freshly
        // minted identity lived only in memory. Every launch of an install that
        // never renamed itself then generated a *new* device ID and uploaded the
        // same lifetime totals as a brand-new leaderboard row — the "two names,
        // identical time back" duplicates. Writing here pins the identity to the
        // install alongside history.json, so a reinstall that finds the existing
        // data also finds the existing device ID.
        self.file.save(identity)
    }

    private static func makeIdentity() -> AnalyticsIdentity {
        AnalyticsIdentity(deviceId: UUID().uuidString, displayName: LeaderboardAlias.random())
    }

    static func randomDisplayName() -> String {
        LeaderboardAlias.random()
    }
}

// MARK: - Wire types

struct LeaderboardRow: Codable, Identifiable {
    var displayName: String
    var minutesSaved: Int
    var rank: Int
    var id: String { "\(rank)-\(displayName)" }

    enum CodingKeys: String, CodingKey { case displayName, minutesSaved, rank }
}

struct YouRow: Codable {
    var displayName: String
    var minutesSaved: Int
    var rank: Int
    var inTop: Bool
}

struct LeaderboardResponse: Codable {
    var top: [LeaderboardRow]
    var you: YouRow?
}

// MARK: - Client

private struct LeaderboardDeletionBaseline: Codable {
    var deviceId: String
    var dailyWords: [String: Int]
    var snippetsCount: Int
    var dictionaryCount: Int
    var hadProfile: Bool
    var pending: Bool
}

@MainActor
final class AnalyticsClient: ObservableObject {
    @Published private(set) var leaderboard: LeaderboardResponse?
    @Published private(set) var isLoadingLeaderboard = false
    @Published private(set) var leaderboardError: String?
    @Published private(set) var syncError: String?
    @Published private(set) var deletionMessage: String?
    @Published private(set) var isDeleting = false

    /// Base URL for the analytics API. The same Vercel project the docs site
    /// deploys to — see api/analytics/ingest.js and api/leaderboard.js.
    private let baseURL = URL(string: "https://openvoiceflow.com")!
    private var baselineFile: AppSupport.GuardedFile
    private var baseline: LeaderboardDeletionBaseline?
    private var transportTail: Task<Void, Never>?
    private var lastSyncedAt: Date?
    /// Don't hammer the endpoint on every single dictation — once every few
    /// minutes is plenty for counters that only move in small increments.
    private let minSyncInterval: TimeInterval = 180

    init(directory: URL = AppSupport.dir) {
        var file = AppSupport.GuardedFile(url: directory.appending(path: "leaderboard_deletion_baseline.json"))
        baseline = file.load(LeaderboardDeletionBaseline.self)
        baselineFile = file
        if baseline?.pending == true {
            deletionMessage = "A previous deletion wasn’t confirmed. Sharing is paused; try deleting again."
        } else if file.failed {
            deletionMessage = "Local deletion data couldn’t be read. Keep sharing off and preserve your app data."
        }
    }

    // Clear History resets the source totals, including today's count. Keep the
    // feature offsets and any pending deletion, but stop subtracting old words.
    func historyCleared() {
        guard var updated = baseline, !updated.dailyWords.isEmpty else { return }
        updated.dailyWords = [:]
        guard baselineFile.save(updated) else {
            deletionMessage = "Couldn’t update the deletion checkpoint. Sharing is paused until the checkpoint can be saved."
            return
        }
        baseline = updated
    }

    private func serialized(_ operation: @escaping @MainActor () async -> Bool) async -> Bool {
        let previous = transportTail
        let task = Task { await previous?.value; return await operation() }
        transportTail = Task { _ = await task.value }
        return await task.value
    }

    func syncIfDue(controller: AppController, force: Bool = false) {
        guard controller.settings.shareAnalytics,
              !controller.analyticsIdentity.storageFailed,
              !controller.usageCounters.storageFailed,
              !controller.historyStore.storageFailed,
              !controller.historyStore.historyLoadFailed,
              !controller.historyStore.historyWriteFailed,
              baselineFile.unchanged(), baseline?.pending != true else { return }
        if !force, let last = lastSyncedAt, Date().timeIntervalSince(last) < minSyncInterval { return }
        Task { _ = await syncNow(controller: controller) }
    }

    /// Sends this installation's current aggregate snapshot. Used directly
    /// after a nickname commit; scheduled dictation syncs call through
    /// `syncIfDue` so they remain throttled.
    @discardableResult
    func syncNow(controller: AppController) async -> Bool {
        // Reject requests made while opted out, even if sharing is switched
        // back on before a queued operation would reach the network.
        guard controller.settings.shareAnalytics,
              !controller.analyticsIdentity.storageFailed,
              !controller.usageCounters.storageFailed else { return false }
        return await serialized { [self] in await sendSnapshot(controller: controller) }
    }

    private func sendSnapshot(controller: AppController) async -> Bool {
        guard controller.settings.shareAnalytics,
              !controller.analyticsIdentity.storageFailed,
              !controller.usageCounters.storageFailed,
              !controller.historyStore.storageFailed,
              !controller.historyStore.historyLoadFailed,
              !controller.historyStore.historyWriteFailed,
              baselineFile.unchanged(), baseline?.pending != true else { return false }
        let identity = controller.analyticsIdentity.identity
        let history = controller.historyStore
        let settings = controller.settings
        if let baseline, baseline.deviceId != identity.deviceId { return false }
        var freshDays = history.dailyWords
        if let baseline {
            for (day, total) in history.dailyWords {
                freshDays[day] = max(0, total - max(0, baseline.dailyWords[day] ?? 0))
            }
        }
        let words = freshDays.values.reduce(0, +)
        let streak = HistoryStore.streak(in: freshDays)

        var body: [String: Any] = [
            "deviceId": identity.deviceId,
            "displayName": identity.displayName,
            "wordsTotal": words,
            "minutesSaved": HistoryStore.minutes(fromWords: words),
            "streakDays": streak,
            "appVersion": UpdaterController.shared.appVersion,
            "featureUsage": [
                "cleanupEnabled": settings.backend != .none &&
                    (baseline == nil || controller.usageCounters.payload[UsageCounters.Event.cleanupBackendChanged.rawValue] != nil),
                "snippetsCount": max(0, controller.snippetStore.snippets.count - (baseline?.snippetsCount ?? 0)),
                "dictionaryCount": max(0, controller.dictionaryStore.entries.count - (baseline?.dictionaryCount ?? 0)),
                "hasKnowMeProfile": controller.profileStore.hasProfile &&
                    (baseline?.hadProfile != true ||
                     controller.usageCounters.payload[UsageCounters.Event.knowMeInterviewFinished.rawValue] != nil),
            ],
            // Which panes and features this install actually uses: counter
            // names and totals, nothing else. See UsageCounters.
            "events": controller.usageCounters.payload,
        ]
        if baseline == nil, let firstUse = settings.firstUseDate {
            body["firstUseDate"] = ISO8601DateFormatter().string(from: firstUse)
        }
        // Resent on every sync until the server accepts it — harmless, since
        // the first sync to report a referrer is the one that sticks (see
        // upsertDevice in the openvoiceflow-web repo). See ReferralStore.swift.
        if baseline == nil, let pending = ReferralAttributionCapture.pending {
            body["referredBy"] = pending.referredBy
            body["referredBySig"] = pending.sig
        }

        var req = URLRequest(url: baseURL.appending(path: "api/analytics/ingest"))
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                syncError = "Couldn’t update the leaderboard. Check your connection and try again."
                return false
            }
            lastSyncedAt = Date()
            syncError = nil
            return true
        } catch {
            syncError = "Couldn’t update the leaderboard. Check your connection and try again."
            return false
        }
    }

    /// Sends one satisfaction rating from the CsatView card. Unlike the usage
    /// sync this is an explicit action — the person pressed Send — so it does
    /// not ride the sharing toggle; that toggle only decides whether the
    /// anonymous device ID goes along so the rating can be read next to this
    /// install's row. `responseId` is minted by the caller and reused on a
    /// retry, so a dropped connection cannot count a rating twice.
    func submitCsat(
        responseId: UUID, rating: Int, comment: String, controller: AppController
    ) async -> Bool {
        var body: [String: Any] = [
            "responseId": responseId.uuidString,
            "rating": rating,
            "appVersion": UpdaterController.shared.appVersion,
        ]
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { body["comment"] = String(trimmed.prefix(CsatView.maxCommentLength)) }
        if controller.settings.shareAnalytics {
            body["deviceId"] = controller.analyticsIdentity.identity.deviceId
        }
        var req = URLRequest(url: baseURL.appending(path: "api/analytics/csat"))
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return false }
            return true
        } catch {
            return false
        }
    }

    /// Deletes this device's row from the leaderboard/analytics table
    /// entirely (right-to-erasure). Does not touch the local sharing
    /// toggle — call this from an explicit "Delete my leaderboard data"
    /// action, separate from just turning sharing off.
    @discardableResult
    func deleteMyData(controller: AppController) async -> Bool {
        guard !isDeleting else { return false }
        isDeleting = true
        deletionMessage = nil
        defer { isDeleting = false }
        return await serialized { [self] in
            await erase(controller: controller)
        }
    }

    private func erase(controller: AppController) async -> Bool {
        let deviceId = controller.analyticsIdentity.identity.deviceId
        let history = controller.historyStore
        guard !controller.analyticsIdentity.storageFailed,
              !history.storageFailed, !history.historyLoadFailed, !history.historyWriteFailed,
              baselineFile.unchanged(), baseline?.deviceId == nil || baseline?.deviceId == deviceId else {
            deletionMessage = "Local data couldn’t be read safely. Keep sharing off, preserve your app data, then try again."
            return false
        }
        let pending = LeaderboardDeletionBaseline(
            deviceId: deviceId, dailyWords: history.dailyWords,
            snippetsCount: controller.snippetStore.snippets.count,
            dictionaryCount: controller.dictionaryStore.entries.count,
            hadProfile: controller.profileStore.hasProfile, pending: true
        )
        guard baselineFile.save(pending) else {
            deletionMessage = "Couldn’t save the deletion checkpoint. Keep sharing off, free up space or restore write access, then try again."
            return false
        }
        baseline = pending
        var components = URLComponents(url: baseURL.appending(path: "api/analytics/ingest"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "deviceId", value: deviceId)]
        guard let url = components.url else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        req.timeoutInterval = 10
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                deletionMessage = "Deletion wasn’t confirmed by the server. Sharing is paused; try again or contact support."
                return false
            }
            if http.statusCode == 403 {
                deletionMessage = "Server denied deletion (403). Sharing is paused; contact support and retry."
                return false
            }
            struct Receipt: Decodable { let ok: Bool }
            guard http.statusCode == 204 || (http.statusCode == 200 &&
                    (try? JSONDecoder().decode(Receipt.self, from: data))?.ok == true) else {
                deletionMessage = "Server deletion failed (\(http.statusCode)). Sharing is paused; try again later."
                return false
            }
        } catch {
            deletionMessage = "Deletion couldn’t reach the server. Sharing is paused; check your connection and try again."
            return false
        }
        controller.usageCounters.reset()
        if controller.usageCounters.storageFailed {
            deletionMessage = "Server deletion succeeded, but local usage counters couldn’t be reset. Keep sharing off and restore write access."
            return false
        }
        // History may have been cleared while the server was responding.
        var confirmed = baseline ?? pending
        confirmed.pending = false
        guard baselineFile.save(confirmed) else {
            deletionMessage = "Server deletion succeeded, but the local checkpoint couldn’t be saved. Sharing remains paused; restore write access and try again."
            return false
        }
        baseline = confirmed
        leaderboard = nil
        syncError = nil
        lastSyncedAt = nil
        deletionMessage = "Leaderboard data deleted. Local History is unchanged; future sharing starts with new activity."
        return true
    }

    /// Fetches the leaderboard. Safe to call whether or not sharing is on —
    /// the endpoint just won't know this device if it never sent data, and
    /// `you` comes back nil.
    func fetchLeaderboard(deviceId: String) async {
        isLoadingLeaderboard = true
        leaderboardError = nil
        defer { isLoadingLeaderboard = false }
        var components = URLComponents(url: baseURL.appending(path: "api/leaderboard"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "deviceId", value: deviceId)]
        guard let url = components.url else {
            leaderboardError = "Couldn’t load the leaderboard. Try again."
            return
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                leaderboardError = "Couldn’t load the leaderboard. Check your connection and try again."
                return
            }
            leaderboard = try JSONDecoder().decode(LeaderboardResponse.self, from: data)
            leaderboardError = nil
        } catch {
            leaderboardError = "Couldn’t load the leaderboard. Check your connection and try again."
        }
    }
}
