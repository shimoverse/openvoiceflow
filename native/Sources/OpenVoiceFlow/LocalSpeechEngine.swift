import Foundation

/// One warm, bundled worker per active MLX model. Keep blocking pipe IO off
/// Swift's cooperative executors, and bound both startup and inference time.
final class LocalSpeechEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.openvoiceflow.speech-worker", qos: .userInitiated)
    private let run = WhistleRun()
    private let input = Pipe()
    private let output = Pipe()
    private let process = Process()
    private let model: LocalModel

    init(model: LocalModel) { self.model = model }
    deinit { stop() }

    func stop() { run.cancel() }
    var isRunning: Bool { !run.isStopped && process.isRunning }

    func start(at folder: URL, executable: URL = LocalModel.helper) async throws {
        try await perform(seconds: 120) { [self] in
            process.executableURL = executable
            process.arguments = [model.id, folder.path]
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.environment = ["HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(),
                                   "HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1"]
            _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            try run.attach(process)
            try process.run()
            if run.isStopped { run.cancel(); throw CancellationError() }
            let status = try SpeechFrames.read(output.fileHandleForReading, limit: 16)
            guard status == Data("ready".utf8) else { throw LocalSpeechError.failed }
            return ""
        }
    }

    /// Preview and final requests use the same serial worker. If key-up cancels a
    /// preview, let it drain its response so the final request gets its own frame.
    func preview(_ samples: [Float], language: String) async -> String? {
        guard model == .parakeet, isRunning, !Task.isCancelled,
              samples.count > 8_000, samples.count <= 8 * 16_000 else { return nil }
        let result = try? await recognize(samples, language: language, preview: true)
        return Task.isCancelled ? nil : result
    }

    func transcribe(_ samples: [Float], language: String) async throws -> String {
        try await recognize(samples, language: language, preview: false)
    }

    private func recognize(_ samples: [Float], language: String, preview: Bool) async throws -> String {
        if samples.isEmpty { return "" }
        let mixed = language == "en+hi" && LocalModel.allowsMixed(model.id)
        guard model == .parakeet || mixed || model.supports(language) else { throw LocalSpeechError.language }
        let hint = model == .qwen && !mixed ? LocalModel.displayName(language) : language
        return try await perform(seconds: preview ? 5 : max(60, samples.count / 8000), stopOnCancel: !preview) { [self] in
            guard isRunning else { throw LocalSpeechError.failed }
            let out = input.fileHandleForWriting
            try SpeechFrames.send(Data(hint.utf8), to: out)
            try SpeechFrames.send(samples.withUnsafeBytes { Data($0) }, to: out)
            let data = try SpeechFrames.read(output.fileHandleForReading, limit: 4 * 1024 * 1024)
            guard let result = String(data: data, encoding: .utf8) else { throw LocalSpeechError.failed }
            return result
        }
    }

    @discardableResult
    private func perform(seconds: Int, stopOnCancel: Bool = true, _ work: @escaping @Sendable () throws -> String) async throws -> String {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    let timeout = DispatchWorkItem { [weak self] in self?.run.timeout() }
                    DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(seconds), execute: timeout)
                    defer { timeout.cancel() }
                    do {
                        let value = try work()
                        guard !run.isStopped else { throw CancellationError() }
                        continuation.resume(returning: value)
                    } catch {
                        let stopped = run.isStopped
                        stop()
                        if run.isTimedOut { continuation.resume(throwing: LocalSpeechError.timeout) }
                        else if stopped { continuation.resume(throwing: CancellationError()) }
                        else { continuation.resume(throwing: LocalSpeechError.failed) }
                    }
                }
            }
        } onCancel: { [weak self] in if stopOnCancel { self?.stop() } }
    }
}
