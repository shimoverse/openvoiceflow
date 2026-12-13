import AppKit
import Foundation

// Transport and default attribution lookup are inert in this synthetic build;
// the production AnalyticsClient guards and store owners run unchanged.
@MainActor struct NoNetworkSession {
    static var requests: [URLRequest] = []
    static var statuses: [Int] = []
    static var failNext = false
    static var receipt = Data(#"{"ok":true}"#.utf8)
    static var holdPost = false
    static var pendingPost: CheckedContinuation<Void, Never>?
    static var holdDelete = false
    static var pendingDelete: CheckedContinuation<Void, Never>?
    static let shared = NoNetworkSession()
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        Self.requests.append(request)
        if request.httpMethod == "POST" && Self.holdPost {
            await withCheckedContinuation { Self.pendingPost = $0 }
        }
        if request.httpMethod == "DELETE" && Self.holdDelete {
            await withCheckedContinuation { Self.pendingDelete = $0 }
        }
        if Self.failNext {
            Self.failNext = false
            throw URLError(.notConnectedToInternet)
        }
        let status = Self.statuses.isEmpty ? 200 : Self.statuses.removeFirst()
        return (Self.receipt, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
    func data(from url: URL) async throws -> (Data, URLResponse) {
        Self.requests.append(URLRequest(url: url))
        return (Data(), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
struct Settings {
    enum Style: String { case `default`, code, email, casual, formal }
    enum Backend { case none, local }
    var shareAnalytics = true
    var backend: Backend = .none
    var firstUseDate: Date? = nil
}
@MainActor final class UpdaterController {
    static let shared = UpdaterController()
    let appVersion = "synthetic"
}
enum CsatView { static let maxCommentLength = 500 }
@MainActor final class AppController {
    var settings = Settings()
    let analyticsIdentity: AnalyticsIdentityStore
    let usageCounters: UsageCounters
    let historyStore: HistoryStore
    let snippetStore: SnippetStore
    let dictionaryStore: DictionaryStore
    let profileStore: ProfileStore
    init(directory: URL) {
        analyticsIdentity = AnalyticsIdentityStore(directory: directory)
        usageCounters = UsageCounters(directory: directory)
        historyStore = HistoryStore(directory: directory)
        snippetStore = SnippetStore(directory: directory)
        dictionaryStore = DictionaryStore(directory: directory)
        profileStore = ProfileStore(directory: directory)
    }
}

@main @MainActor struct AnalyticsSyncContracts {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "ovf-analytics-contract-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let malformed = Data("synthetic-malformed".utf8)
        for (name, file) in [("malformed-stats", "stats.json"),
                             ("malformed-history", "history.json"),
                             ("malformed-identity", AnalyticsIdentityStore.fileName),
                             ("malformed-counters", "usage_counters.json")] {
            let directory = root.appending(path: name)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try malformed.write(to: directory.appending(path: file))
            let controller = AppController(directory: directory)
            let client = AnalyticsClient(directory: directory)
            let synced = await client.syncNow(controller: controller)
            precondition(!synced, "\(name) must block manual sync")
            client.syncIfDue(controller: controller, force: true)
            // Let a mistakenly scheduled task complete without allowing a real request.
            try await Task.sleep(nanoseconds: 20_000_000)
            precondition(NoNetworkSession.requests.isEmpty, "\(name) must not send any request")
        }
        let failedWrite = root.appending(path: "failed-history-write")
        try FileManager.default.createDirectory(at: failedWrite, withIntermediateDirectories: true)
        try malformed.write(to: failedWrite.appending(path: "history-pending.json"))
        let failedController = AppController(directory: failedWrite)
        failedController.historyStore.record(app: "Synthetic Editor", text: "synthetic", words: 1)
        precondition(failedController.historyStore.historyWriteFailed)
        let blocked = await AnalyticsClient(directory: failedWrite).syncNow(controller: failedController)
        precondition(!blocked && NoNetworkSession.requests.isEmpty, "failed history writes cannot sync")

        let fresh = root.appending(path: "fresh")
        try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
        let valid = AppController(directory: fresh)
        valid.historyStore.record(app: "Synthetic Editor", text: "two words", words: 2)
        let sent = await AnalyticsClient(directory: fresh).syncNow(controller: valid)
        precondition(sent && NoNetworkSession.requests.count == 1, "healthy aggregate still syncs to inert transport")
        valid.snippetStore.add(trigger: "project", expansion: "short")
        valid.snippetStore.add(trigger: "project link", expansion: "long")
        precondition(valid.snippetStore.match("Project link!") == "long")
        precondition(valid.snippetStore.match("Project linked") == "short")
        precondition(valid.snippetStore.match("projector") == nil)
        try await deletionContracts(in: root)
        print("Uncertain aggregate/identity/history owners block manual and scheduled analytics sync")
    }

    static func payload(_ request: URLRequest) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
    }

    static func deletionContracts(in root: URL) async throws {
        let directory = root.appending(path: "erasure")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let controller = AppController(directory: directory)
        controller.historyStore.record(app: "Synthetic Editor", text: "old words", words: 80)
        controller.usageCounters.record(.paneHome)
        controller.snippetStore.add(trigger: "old", expansion: "local")
        controller.dictionaryStore.add(word: "Local")
        controller.profileStore.profile.name = "Synthetic"
        controller.settings.firstUseDate = Date(timeIntervalSince1970: 1_700_000_000)
        controller.settings.shareAnalytics = false
        let client = AnalyticsClient(directory: directory)
        for status in [403, 500] {
            NoNetworkSession.statuses = [status]
            let erased = await client.deleteMyData(controller: controller)
            precondition(!erased && client.deletionMessage != nil, "HTTP \(status) reported erasure")
            if status == 403 {
                precondition(client.deletionMessage?.contains("support") == true,
                             "HTTP 403 needs an authorization-specific recovery action")
            }
            precondition(controller.usageCounters.payload[UsageCounters.Event.paneHome.rawValue] == 1,
                         "HTTP \(status) erased local counters without server erasure")
        }
        NoNetworkSession.receipt = Data("<html>Unavailable</html>".utf8)
        let redirected = await client.deleteMyData(controller: controller)
        precondition(!redirected && !controller.usageCounters.payload.isEmpty, "HTML response confirmed deletion")
        NoNetworkSession.receipt = Data(#"{"ok":true}"#.utf8)
        NoNetworkSession.failNext = true
        let offline = await client.deleteMyData(controller: controller)
        precondition(!offline && client.deletionMessage != nil, "offline erasure reported success")
        precondition(controller.usageCounters.payload[UsageCounters.Event.paneHome.rawValue] == 1,
                     "offline erasure erased local counters")
        let blockedAfterFailure = await client.syncNow(controller: controller)
        precondition(!blockedAfterFailure, "failed deletion must pause sharing")
        controller.settings.shareAnalytics = true
        let restartPending = AnalyticsClient(directory: directory)
        let pendingSync = await restartPending.syncNow(controller: controller)
        precondition(!pendingSync && restartPending.deletionMessage != nil,
                     "restarting after failed deletion must keep sharing paused and show retry")
        controller.settings.shareAnalytics = false
        NoNetworkSession.statuses = [204]
        let deleted = await client.deleteMyData(controller: controller)
        precondition(deleted && client.deletionMessage != nil, "HTTP 204 failed to report erasure")
        precondition(controller.usageCounters.payload.isEmpty, "successful deletion should clear only usage counters")
        precondition(controller.historyStore.totalWords == 80 && !controller.historyStore.entries.isEmpty,
                     "deletion must preserve local History")
        controller.settings.shareAnalytics = true
        let resumed = await client.syncNow(controller: controller)
        precondition(resumed, "sharing should resume after successful erasure")
        let zero = try payload(NoNetworkSession.requests.last!)
        precondition(zero["wordsTotal"] as? Int == 0 && zero["minutesSaved"] as? Int == 0 &&
                     zero["streakDays"] as? Int == 0 && (zero["events"] as? [String: Int])?.isEmpty == true,
                     "post-delete sync reuploaded old lifetime totals")
        let oldFeatures = zero["featureUsage"] as! [String: Any]
        precondition(oldFeatures["snippetsCount"] as? Int == 0 && oldFeatures["dictionaryCount"] as? Int == 0 &&
                     oldFeatures["hasKnowMeProfile"] as? Bool == false && zero["firstUseDate"] == nil,
                     "post-delete sync reuploaded old feature/profile metadata")
        controller.historyStore.record(app: "Synthetic Editor", text: "new words", words: 40)
        controller.snippetStore.add(trigger: "new", expansion: "local")
        let restarted = AnalyticsClient(directory: directory)
        let restartedSync = await restarted.syncNow(controller: controller)
        precondition(restartedSync, "sharing should survive restart")
        let fresh = try payload(NoNetworkSession.requests.last!)
        precondition(fresh["wordsTotal"] as? Int == 40 && fresh["minutesSaved"] as? Int == 1 &&
                     fresh["streakDays"] as? Int == 1, "post-delete sharing did not start at deletion baseline")
        precondition((fresh["featureUsage"] as? [String: Any])?["snippetsCount"] as? Int == 1,
                     "post-delete new feature activity did not resume")
        controller.historyStore.onDailyWordsCleared = { restarted.historyCleared() }
        controller.historyStore.clearAll(keepingFirst: true)
        controller.historyStore.record(app: "Synthetic Editor", text: "after clear", words: 10)
        let afterClear = AnalyticsClient(directory: directory)
        let afterClearSync = await afterClear.syncNow(controller: controller)
        precondition(afterClearSync, "sharing should survive clearing History and restarting")
        let cleared = try payload(NoNetworkSession.requests.last!)
        precondition(cleared["wordsTotal"] as? Int == 10 && cleared["streakDays"] as? Int == 1,
                     "old deletion offsets hid new same-day words after History was cleared")
        precondition((cleared["featureUsage"] as? [String: Any])?["snippetsCount"] as? Int == 1,
                     "clearing History must retain the feature offsets")
        try Data("{damaged".utf8).write(to: directory.appending(path: "leaderboard_deletion_baseline.json"))
        let damagedClient = AnalyticsClient(directory: directory)
        let countBeforeDamage = NoNetworkSession.requests.count
        let damagedSync = await damagedClient.syncNow(controller: controller)
        precondition(!damagedSync && NoNetworkSession.requests.count == countBeforeDamage,
                     "a damaged deletion checkpoint allowed historical reupload")

        let racingDirectory = root.appending(path: "inflight")
        try FileManager.default.createDirectory(at: racingDirectory, withIntermediateDirectories: true)
        let racing = AppController(directory: racingDirectory)
        racing.historyStore.record(app: "Synthetic Editor", text: "before", words: 120)
        let racingClient = AnalyticsClient(directory: racingDirectory)
        NoNetworkSession.holdPost = true
        let post = Task { await racingClient.syncNow(controller: racing) }
        for _ in 0..<100 where NoNetworkSession.pendingPost == nil { await Task.yield() }
        precondition(NoNetworkSession.pendingPost != nil, "in-flight POST fixture did not pause")
        let delete = Task { await racingClient.deleteMyData(controller: racing) }
        for _ in 0..<100 { await Task.yield() }
        precondition(!NoNetworkSession.requests.contains { $0.httpMethod == "DELETE" &&
            $0.url?.query?.contains(racing.analyticsIdentity.identity.deviceId) == true },
            "DELETE overtook an in-flight POST")
        NoNetworkSession.holdPost = false
        NoNetworkSession.pendingPost?.resume()
        NoNetworkSession.pendingPost = nil
        _ = await post.value
        let raceDeleted = await delete.value
        precondition(raceDeleted && NoNetworkSession.requests.last?.httpMethod == "DELETE",
                     "an in-flight POST followed successful DELETE")

        let queuedDirectory = root.appending(path: "queued-after-delete")
        try FileManager.default.createDirectory(at: queuedDirectory, withIntermediateDirectories: true)
        let queued = AppController(directory: queuedDirectory)
        queued.historyStore.record(app: "Synthetic Editor", text: "old", words: 120)
        let queuedClient = AnalyticsClient(directory: queuedDirectory)
        NoNetworkSession.holdDelete = true
        let erasure = Task { await queuedClient.deleteMyData(controller: queued) }
        for _ in 0..<100 where NoNetworkSession.pendingDelete == nil { await Task.yield() }
        precondition(NoNetworkSession.pendingDelete != nil, "in-flight DELETE fixture did not pause")
        let requestCount = NoNetworkSession.requests.count
        let queuedPost = Task { await queuedClient.syncNow(controller: queued) }
        for _ in 0..<100 { await Task.yield() }
        precondition(NoNetworkSession.requests.count == requestCount, "POST started before DELETE finished")
        NoNetworkSession.holdDelete = false
        NoNetworkSession.pendingDelete?.resume()
        NoNetworkSession.pendingDelete = nil
        let erasureConfirmed = await erasure.value
        let postResumed = await queuedPost.value
        precondition(erasureConfirmed, "queued DELETE failed")
        precondition(postResumed, "queued POST never resumed")
        let afterDelete = try payload(NoNetworkSession.requests.last!)
        precondition(afterDelete["wordsTotal"] as? Int == 0 && afterDelete["minutesSaved"] as? Int == 0,
                     "queued POST sent historical totals after DELETE")
    }
}
