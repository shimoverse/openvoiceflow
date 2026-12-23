import Combine
import Foundation

enum DiagnosticStage: String, Codable, Hashable { case capture, transcription, cleanup, paste, history }

/// Only fixed technical categories are available to automatic reports.
enum DiagnosticReason: String, Codable, Hashable {
    case ok, disabled, dispatched, superseded
    case microphoneUnavailable, noAudio, emptyTranscription, transcriptionFailed, transcriptionTimeout, transcriptionStillRunning
    case modelUnavailable, modelIntegrity, unsupportedLanguage, cloudFallback
    case missingKey, invalidKey, accessDenied, insufficientCredits, invalidModel, badRequest, rateLimited
    case unavailable, contextOverflow, timeout, providerError, malformedResponse, storageUnavailable, suspiciousOutput
    case pasteUnconfirmed, targetChanged, fieldUnverified, unsafeField, accessibilityMissing
    case clipboardChanged, clipboardSnapshotFailed, clipboardWriteFailed, pasteEventFailed, pasteUnavailable
    case historyWriteFailed

    var shouldSend: Bool {
        switch self {
        case .ok, .disabled, .dispatched, .superseded: return false
        default: return true
        }
    }
}

struct DiagnosticEvent: Codable, Hashable {
    let stage: DiagnosticStage
    let reason: DiagnosticReason
    let destination: String
    let model: String
    let backend: String
    let engine: String
    let durationMs: Int
    let autoPaste: Bool
    let cursorPaste: Bool
    let clipboardCopy: Bool

    /// Known product identifiers only. Unknown apps, custom model names and
    /// provider errors must never become arbitrary strings in a report.
    static func destination(_ bundleID: String?) -> String {
        switch bundleID {
        case "com.openai.codex": return "codex"
        case "com.todesktop.230313mzl4w4u92": return "cursor"
        case "com.microsoft.VSCode": return "vscode"
        case "com.apple.Safari": return "safari"
        case "com.google.Chrome", "com.google.Chrome.canary": return "chrome"
        case "org.mozilla.firefox": return "firefox"
        case "com.microsoft.edgemac": return "edge"
        case "com.brave.Browser": return "brave"
        case "com.tinyspeck.slackmacgap": return "slack"
        case "com.hnc.Discord": return "discord"
        case "com.anthropic.claudefordesktop": return "claude"
        case "com.microsoft.Word": return "word"
        case "com.apple.Notes": return "notes"
        case "com.apple.TextEdit": return "textedit"
        case "com.apple.mail": return "mail"
        case "com.apple.MobileSMS": return "messages"
        case "app.openvoiceflow": return "openvoiceflow"
        default: return "other"
        }
    }

    static func model(_ id: String) -> String {
        let known = ["base.en", "base", "tiny", "small", "medium", "large-v3", "large-v3-v20240930",
                     "parakeet-v3", "qwen3-asr-1.7b", "tara", "whistle"]
        return known.contains(id) ? id : "other"
    }

    static func milliseconds(_ interval: TimeInterval) -> Int {
        guard interval.isFinite else { return 0 }
        return Int(max(0, min(interval * 1000, 3_600_000)))
    }
}

struct DiagnosticReport: Codable, Equatable {
    enum Kind: String, Codable { case automatic, manual }
    let id: UUID
    let kind: Kind
    let version: String
    let build: Int
    let os: String
    let arch: String
    let events: [DiagnosticEvent]
    let message: String?
    let email: String?
    /// Only the person reporting a problem can confirm a missed paste.
    let pasteMissed: Bool?

    init(id: UUID = UUID(), kind: Kind, events: [DiagnosticEvent], message: String? = nil,
         email: String? = nil, pasteMissed: Bool = false) {
        self.id = id
        self.kind = kind
        version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0
        let system = ProcessInfo.processInfo.operatingSystemVersion
        os = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        #if arch(arm64)
        arch = "arm64"
        #else
        arch = "x86_64"
        #endif
        self.events = events
        self.message = kind == .manual ? message : nil
        self.email = kind == .manual ? email : nil
        self.pasteMissed = kind == .manual && pasteMissed ? true : nil
    }
}

enum DiagnosticTransportError: Error { case rejected }

private final class DiagnosticTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func send(_ report: DiagnosticReport) async throws -> Bool {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config, delegate: DiagnosticTransport(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: URL(string: "https://openvoiceflow.com/api/analytics/diagnostics")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(report)
        try Task.checkCancellation()
        let (_, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        if [400, 413, 422].contains(status ?? 0) { throw DiagnosticTransportError.rejected }
        return status == 204
    }
}

@MainActor final class DictationDiagnostics: ObservableObject {
    static let shared = DictationDiagnostics()
    private struct Queued: Codable { let report: DiagnosticReport; let date: Date }
    private let preference = "automaticDictationDiagnosticReports"
    private let queueKey = "pendingDictationDiagnosticReports"
    private let defaults: UserDefaults
    private let send: (DiagnosticReport) async throws -> Bool
    private let networkAllowed: Bool
    private var queue: [Queued] = []
    private var worker: Task<Void, Never>?
    private var generation = 0
    private var lastAutomatic: [DiagnosticEvent: Date] = [:]
    // A slow paste can finish after the next recording starts. The local
    // operation key keeps their automatic reports separate and never leaves the Mac.
    private var trace: [(operation: UUID, event: DiagnosticEvent)] = []
    private var privateMode = false
    private var started = false
    @Published private(set) var enabled = false
    @Published private(set) var recent: [DiagnosticEvent] = []

    nonisolated static var shippingBuild: Bool {
        #if DEBUG
        return false
        #else
        return Bundle.main.bundleIdentifier == "app.openvoiceflow"
        #endif
    }

    init(defaults: UserDefaults = .standard, networkAllowed: Bool = DictationDiagnostics.shippingBuild,
         send: @escaping (DiagnosticReport) async throws -> Bool = DiagnosticTransport.send) {
        self.defaults = defaults
        self.networkAllowed = networkAllowed
        self.send = send
    }

    func start(defaultEnabled: Bool, privateMode: Bool) {
        guard !started else { return }
        started = true
        self.privateMode = privateMode
        enabled = defaults.object(forKey: preference) as? Bool ?? defaultEnabled
        defaults.set(enabled, forKey: preference)
        if enabled, let data = defaults.data(forKey: queueKey),
           let saved = try? JSONDecoder().decode([Queued].self, from: data) {
            queue = Array(saved.suffix(30))
        }
        prune()
        kick()
    }

    func setEnabled(_ value: Bool) {
        guard started, value != enabled else { return }
        enabled = value
        defaults.set(value, forKey: preference)
        stopWorker()
        queue.removeAll()
        lastAutomatic.removeAll()
        trace.removeAll()
        persist()
    }

    func setPrivateMode(_ value: Bool) {
        privateMode = value
        if value {
            recent.removeAll()
            trace.removeAll()
            stopWorker()
        } else { kick() }
    }

    func record(_ event: DiagnosticEvent, operation: UUID, now: Date = Date(), allowAutomatic: Bool = true) {
        guard started, !privateMode else { return }
        recent.append(event)
        if recent.count > 12 { recent.removeFirst(recent.count - 12) }
        guard enabled, networkAllowed, allowAutomatic else { return }
        trace.append((operation, event))
        if trace.count > 12 { trace.removeFirst(trace.count - 12) }
        guard event.reason.shouldSend else { return }
        prune(now: now)
        // Suppress bursts of the same failure signature, independent of timing.
        let duplicate = lastAutomatic.contains { old, time in
            old.stage == event.stage && old.reason == event.reason && old.destination == event.destination &&
            old.model == event.model && old.backend == event.backend && old.engine == event.engine &&
            now.timeIntervalSince(time) < 60
        }
        guard !duplicate else { return }
        lastAutomatic[event] = now
        let steps = trace.compactMap { $0.operation == operation ? $0.event : nil }
        queue.append(.init(report: .init(kind: .automatic, events: steps), date: now))
        if queue.count > 30 { queue.removeFirst(queue.count - 30) }
        persist()
        kick()
    }

    func submit(_ report: DiagnosticReport) async -> Bool {
        guard networkAllowed, report.kind == .manual else { return false }
        return (try? await send(report)) == true
    }

    private func prune(now: Date = Date()) {
        queue.removeAll { now.timeIntervalSince($0.date) > 7 * 86400 || $0.date > now }
        lastAutomatic = lastAutomatic.filter { now.timeIntervalSince($0.value) < 60 }
        persist()
    }

    private func persist() {
        if queue.isEmpty { defaults.removeObject(forKey: queueKey) }
        else if let data = try? JSONEncoder().encode(queue) { defaults.set(data, forKey: queueKey) }
    }

    private func stopWorker() {
        generation += 1
        worker?.cancel()
        worker = nil
    }

    private func kick() {
        guard enabled, networkAllowed, !privateMode, !queue.isEmpty, worker == nil else { return }
        let token = generation
        worker = Task {
            defer { if generation == token { worker = nil } }
            while !Task.isCancelled && generation == token && enabled && !privateMode {
                prune()
                guard let next = queue.first else { return }
                let finished: Bool
                do { finished = try await send(next.report) }
                catch DiagnosticTransportError.rejected { finished = true }
                catch { finished = false }
                guard !Task.isCancelled, generation == token else { return }
                if finished {
                    queue.removeAll { $0.report.id == next.report.id }
                    persist()
                } else {
                    try? await Task.sleep(for: .seconds(60))
                }
            }
        }
    }
}
