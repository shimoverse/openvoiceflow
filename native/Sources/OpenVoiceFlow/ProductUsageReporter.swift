import Foundation

/// The signed installer sends small, content-free batches to our first-party
/// API. Google receives only events permitted by the server's regional policy
/// and the user's choice. No Google SDK or permanent device identifier ships
/// in the app. The existing leaderboard remains a separate service.
@MainActor
final class ProductUsageReporter {
    nonisolated static var available: Bool {
        #if OVF_OFFICIAL_DISTRIBUTION && !DEBUG
        true
        #else
        false
        #endif
    }

    private struct Batch: Encodable {
        let batchId: UUID
        let sessionId: UUID
        let appVersion: String
        let googlePreference: Settings.GoogleAnalyticsPreference
        let events: [String: Int]
    }

    private var counts: [String: Int] = [:]
    private var pending: Batch?
    private var worker: Task<Void, Never>?
    private var generation = 0
    private var sessionId = UUID()
    private var lastInteraction: Date?
    private let dayKey = "productUsageLastActiveUTCDate"
    private let firstOpenKey = "productUsageFirstOpenRecorded"

    func firstOpen(isNewInstall: Bool, preference: Settings.GoogleAnalyticsPreference) {
        guard Self.available, isNewInstall, !UserDefaults.standard.bool(forKey: firstOpenKey) else { return }
        UserDefaults.standard.set(true, forKey: firstOpenKey)
        record(.newInstallOpened, preference: preference)
    }

    func record(_ event: UsageCounters.Event, preference: Settings.GoogleAnalyticsPreference) {
        guard Self.available else { return }
        let now = Date()
        if let lastInteraction, now.timeIntervalSince(lastInteraction) >= 1800 {
            sessionId = UUID()
        }
        lastInteraction = now
        counts[event.rawValue] = min(10_000, counts[event.rawValue, default: 0] + 1)
        // One reporting Mac-day across repeated launches; the day remains on
        // device and the server only receives a counter increment.
        let date = Date().timeIntervalSince1970 / 86_400
        let day = Int(date)
        if UserDefaults.standard.object(forKey: dayKey) as? Int != day {
            UserDefaults.standard.set(day, forKey: dayKey)
            counts[UsageCounters.Event.activeDay.rawValue, default: 0] += 1
        }
        guard worker == nil else { return }
        let current = generation
        worker = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            await self?.flush(preference: preference, generation: current)
        }
    }

    /// A privacy or sharing change discards unsent events and cancels retries.
    /// A new choice never replays events collected under the old choice.
    func reset() {
        generation += 1
        worker?.cancel()
        worker = nil
        counts.removeAll()
        pending = nil
        lastInteraction = nil
        sessionId = UUID()
    }

    private func flush(preference: Settings.GoogleAnalyticsPreference, generation current: Int) async {
        defer { if current == generation { worker = nil } }
        while current == generation && !Task.isCancelled {
            if pending == nil {
                guard !counts.isEmpty else { return }
                pending = Batch(batchId: UUID(), sessionId: sessionId,
                                appVersion: UpdaterController.shared.appVersion,
                                googlePreference: preference, events: counts)
                counts.removeAll()
            }
            guard let batch = pending else { return }
            var request = URLRequest(url: URL(string: "https://openvoiceflow.com/api/analytics/product")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONEncoder().encode(batch)
            request.timeoutInterval = 10
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.urlCache = nil
            let session = URLSession(configuration: config)
            let result = try? await session.data(for: request)
            let response = result?.1 as? HTTPURLResponse
            session.finishTasksAndInvalidate()
            guard current == generation && !Task.isCancelled else { return }
            if let response, (200..<300).contains(response.statusCode) {
                pending = nil
                if counts.isEmpty { return }
                try? await Task.sleep(for: .seconds(5))
            } else if let response, (400..<500).contains(response.statusCode), response.statusCode != 429 {
                // Invalid/unsupported payloads must not stall future collection.
                pending = nil
            } else {
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}
