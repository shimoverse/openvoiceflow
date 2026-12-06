import AppKit
import Foundation

// Transport and default attribution lookup are inert in this synthetic build;
// the production AnalyticsClient guards and store owners run unchanged.
@MainActor struct NoNetworkSession {
    static var requests = 0
    static let shared = NoNetworkSession()
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        Self.requests += 1
        return (Data(), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    func data(from url: URL) async throws -> (Data, URLResponse) {
        Self.requests += 1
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
    let settings = Settings()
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
            let client = AnalyticsClient()
            let synced = await client.syncNow(controller: controller)
            precondition(!synced, "\(name) must block manual sync")
            client.syncIfDue(controller: controller, force: true)
            // Let a mistakenly scheduled task complete without allowing a real request.
            try await Task.sleep(nanoseconds: 20_000_000)
            precondition(NoNetworkSession.requests == 0, "\(name) must not send any request")
        }
        let failedWrite = root.appending(path: "failed-history-write")
        try FileManager.default.createDirectory(at: failedWrite, withIntermediateDirectories: true)
        try malformed.write(to: failedWrite.appending(path: "history-pending.json"))
        let failedController = AppController(directory: failedWrite)
        failedController.historyStore.record(app: "Synthetic Editor", text: "synthetic", words: 1)
        precondition(failedController.historyStore.historyWriteFailed)
        let blocked = await AnalyticsClient().syncNow(controller: failedController)
        precondition(!blocked && NoNetworkSession.requests == 0, "failed history writes cannot sync")

        let fresh = root.appending(path: "fresh")
        try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
        let valid = AppController(directory: fresh)
        valid.historyStore.record(app: "Synthetic Editor", text: "two words", words: 2)
        let sent = await AnalyticsClient().syncNow(controller: valid)
        precondition(sent && NoNetworkSession.requests == 1, "healthy aggregate still syncs to inert transport")
        print("Uncertain aggregate/identity/history owners block manual and scheduled analytics sync")
    }
}
