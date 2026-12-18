import Combine
import CryptoKit
import Darwin
import Foundation

/// The only data that can cross the network. No strings from the stack, absolute
/// addresses, incident UUIDs, diagnostics text or installation identifiers.
struct CrashSummary: Codable, Equatable, Sendable {
    let event: String
    let process: String
    let version: String
    let build: Int
    let os: String
    let binary: UUID
    let exception: String
    let signal: String
    let subsystem: String
    let offsets: [Int]

    private static let exceptions = ["EXC_BAD_ACCESS", "EXC_BAD_INSTRUCTION", "EXC_ARITHMETIC",
                                     "EXC_BREAKPOINT", "EXC_CRASH", "EXC_RESOURCE", "EXC_GUARD"]
    private static let signals = ["SIGABRT", "SIGBUS", "SIGILL", "SIGFPE", "SIGKILL", "SIGSEGV", "SIGTRAP", "SIGPIPE"]
    private static let frameworks = ["AVFAudio", "CoreAudio", "AppKit", "SwiftUI", "SwiftUICore", "CoreML", "Metal", "Sparkle"]

    /// Apple IPS type 309 contains a metadata line followed by the crash JSON.
    /// Inspect the exception backtrace first. A generic abort stack can hide
    /// the actual failing call, e.g. AVFAudio tap installation.
    static func parse(_ data: Data, since: Date, now: Date) -> Self? {
        typealias Object = [String: Any]
        guard let newline = data.firstIndex(of: 10),
              let header = try? JSONSerialization.jsonObject(with: data[..<newline]) as? Object,
              header["bug_type"] as? String == "309",
              let name = header["app_name"] as? String, ["OpenVoiceFlow", "LocalSpeech"].contains(name),
              let id = header["incident_id"] as? String, let incident = UUID(uuidString: id),
              let slice = header["slice_uuid"] as? String, let binary = UUID(uuidString: slice),
              let body = try? JSONSerialization.jsonObject(with: data[(newline + 1)...]) as? Object,
              body["procName"] as? String == name, body["incident"] as? String == id,
              body["isSimulated"] == nil || body["isSimulated"] as? Bool == false,
              body["isNonFatal"] == nil || body["isNonFatal"] as? Bool == false,
              let info = body["bundleInfo"] as? Object,
              let bundle = info["CFBundleIdentifier"] as? String,
              bundle == (name == "OpenVoiceFlow" ? "app.openvoiceflow" : "app.openvoiceflow.LocalSpeech"),
              header["bundleID"] as? String == bundle,
              let when = body["captureTime"] as? String,
              let system = (body["osVersion"] as? Object)?["train"] as? String,
              let fault = body["exception"] as? Object,
              let images = body["usedImages"] as? [Object] else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSS Z"
        guard let captured = formatter.date(from: when), captured >= since, captured <= now else { return nil }
        let version = info["CFBundleShortVersionString"] as? String ?? "0"
        let build = Int(info["CFBundleVersion"] as? String ?? "0") ?? 0
        let os = String(system.dropFirst("macOS ".count))
        let pattern = #"^[0-9]{1,4}(?:\.[0-9]{1,4}){0,2}\z"#
        guard system.hasPrefix("macOS "), os.range(of: pattern, options: .regularExpression) != nil,
              version.range(of: pattern, options: .regularExpression) != nil, (0...99_999_999).contains(build) else { return nil }

        var stack = body["lastExceptionBacktrace"] as? [Object] ?? []
        if let threads = body["threads"] as? [Object], let index = body["faultingThread"] as? Int,
           threads.indices.contains(index), let frames = threads[index]["frames"] as? [Object] {
            stack += frames.prefix(64)
        }
        var subsystem = "other"
        var offsets = [Int]()
        for frame in stack.prefix(128) {
            guard let index = frame["imageIndex"] as? Int, images.indices.contains(index),
                  let image = images[index]["name"] as? String else { continue }
            if image == "AVFAudio", let symbol = frame["symbol"] as? String,
               symbol.contains("InstallTapOnNode") || symbol.contains("installTapOnBus:") {
                subsystem = "microphoneTap"
            } else if subsystem == "other", frameworks.contains(image) { subsystem = image }
            if image == name, let offset = frame["imageOffset"] as? Int,
               (0...Int(Int32.max)).contains(offset), offsets.count < 12, !offsets.contains(offset) {
                offsets.append(offset)
            }
        }
        let hash = SHA256.hash(data: Data(incident.uuidString.utf8)).map { String(format: "%02x", $0) }.joined()
        return Self(event: hash, process: name, version: version, build: build, os: os, binary: binary,
                    exception: exceptions.first { $0 == fault["type"] as? String } ?? "other",
                    signal: signals.first { $0 == fault["signal"] as? String } ?? "other",
                    subsystem: subsystem, offsets: offsets)
    }

    static func recent(in directory: URL, since: Date, now: Date, sent: Set<String>) -> [Self] {
        var results = [Self]()
        var seen = sent
        let limit = 8 * 1024 * 1024
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil,
                options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles]) else { return [] }
        var inspected = 0
        for case let url as URL in files.prefix(4096) {
            if Task.isCancelled || results.count >= 8 || inspected >= 64 { break }
            guard url.pathExtension == "ips",
                  ["OpenVoiceFlow-", "LocalSpeech-"].contains(where: url.lastPathComponent.hasPrefix),
                  let attributes = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  attributes.isRegularFile == true, attributes.isSymbolicLink == false,
                  let date = attributes.contentModificationDate, date >= since,
                  let size = attributes.fileSize, size <= limit else { continue }
            inspected += 1
            let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { continue }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? file.close() }
            var status = stat()
            guard fstat(fd, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
                  status.st_uid == getuid(), status.st_nlink == 1 else { continue }
            guard let data = try? file.read(upToCount: limit + 1), data.count <= limit,
                  let summary = parse(data, since: since, now: now), seen.insert(summary.event).inserted else { continue }
            results.append(summary)
        }
        return results
    }
}

private final class CrashTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func send(_ summary: CrashSummary) async throws -> Bool {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config, delegate: CrashTransport(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: URL(string: "https://openvoiceflow.com/api/analytics/crash")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(summary)
        try Task.checkCancellation()
        let (_, response) = try await session.data(for: request)
        return (response as? HTTPURLResponse)?.statusCode == 204
    }
}

@MainActor
final class CrashReporter: ObservableObject {
    static let shared = CrashReporter()
    // A date marks the start of the *current* enabled period. A stored false
    // survives older app versions rewriting settings.json. Never backfill.
    private let preference = "crashReportingSince"
    private let receipts = "reportedCrashes"
    private let defaults: UserDefaults
    private let directory: URL
    private let send: (CrashSummary) async throws -> Bool
    private var loop: Task<Void, Never>?
    @Published private(set) var enabled: Bool

    init(defaults: UserDefaults = .standard,
         directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports"),
         send: @escaping (CrashSummary) async throws -> Bool = CrashTransport.send) {
        self.defaults = defaults
        self.directory = directory
        self.send = send
        let value = defaults.object(forKey: preference)
        enabled = value == nil || value is Date
    }

    func setEnabled(_ value: Bool) {
        guard value != enabled else { return }
        loop?.cancel()
        loop = nil
        enabled = value
        if value { defaults.set(Date(), forKey: preference) }
        else { defaults.set(false, forKey: preference) }
        defaults.removeObject(forKey: receipts)
        start()
    }

    func start() {
        guard enabled, loop == nil else { return }
        if defaults.object(forKey: preference) == nil { defaults.set(Date(), forKey: preference) }
        #if !DEBUG
        guard Bundle.main.bundleIdentifier == "app.openvoiceflow" else { return }
        loop = Task {
            // Give macOS time to finish the report after a rapid relaunch.
            try? await Task.sleep(for: .seconds(10))
            while !Task.isCancelled {
                await scan()
                // The speech helper can crash while the parent remains open.
                try? await Task.sleep(for: .seconds(15 * 60))
            }
        }
        #endif
    }

    func scan(now: Date = Date()) async {
        guard enabled, let start = defaults.object(forKey: preference) as? Date else { return }
        let since = max(start, now.addingTimeInterval(-7 * 86400))
        let stored = defaults.dictionary(forKey: receipts) as? [String: Date] ?? [:]
        var sent = stored.filter { $0.value >= since }
        if stored.count != sent.count { defaults.set(sent, forKey: receipts) }
        let previous = Set(sent.keys)
        let scan = Task.detached(priority: .utility) { [directory] in
            CrashSummary.recent(in: directory, since: since, now: now, sent: previous)
        }
        let reports = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
        for report in reports {
            guard enabled, !Task.isCancelled, defaults.object(forKey: preference) as? Date == start else { return }
            guard (try? await send(report)) == true else { return }
            guard enabled, !Task.isCancelled, defaults.object(forKey: preference) as? Date == start else { return }
            sent[report.event] = now
            defaults.set(sent, forKey: receipts)
        }
    }
}
