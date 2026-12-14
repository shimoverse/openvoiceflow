import Foundation

/// A connection belongs to exactly one press. No cookies, redirects, transcript
/// logs or replay of recordings to a second provider.
@MainActor protocol MuseSocket: AnyObject {
    func send(_ frame: URLSessionWebSocketTask.Message) async throws
    func receive() async throws -> String
    func close()
}

private final class RejectMuseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor final class MetaSocket: MuseSocket {
    private let session: URLSession
    private let socket: URLSessionWebSocketTask

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config, delegate: RejectMuseRedirects(), delegateQueue: nil)
        socket = session.webSocketTask(with: URL(string: "wss://api.meta.ai/v1/asr/realtime")!)
        socket.maximumMessageSize = 256 * 1024
        socket.resume()
    }

    func send(_ frame: URLSessionWebSocketTask.Message) async throws { try await socket.send(frame) }

    func receive() async throws -> String {
        guard case .string(let json) = try await socket.receive() else { throw URLError(.cannotParseResponse) }
        return json
    }

    func close() {
        socket.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
    }
}

/// The capture buffer doubles as the send queue. Only one small slice is
/// copied at a time, outside the audio callback. If we fall behind, abandon
/// this stream and use the intact local recording instead of dropping words.
@MainActor final class MuseStream {
    typealias Frames = (_ offset: Int, _ limit: Int) -> [Float]?
    private struct Reply: Decodable {
        let sessionId: String?
        let type: String?
        let transcript: String?
        let final: Bool?
    }

    private let socket: MuseSocket
    private let timeout: Duration
    private var writer: Task<Void, Never>?
    private var reader: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var endFrame: Int?
    private var endSent = false
    private var stopped = false
    private var text: String?
    private var waiter: CheckedContinuation<String?, Never>?

    init(socket: MuseSocket, timeout: Duration = .seconds(5)) {
        self.socket = socket
        self.timeout = timeout
    }

    /// See https://dev.meta.ai/docs/speech-to-text. Authenticate in the
    /// initial text frame, never in the URL. No dictionary or profile sent.
    private func connect(key: String, bilingual: Bool) async throws {
        var request: [String: Any] = [
            "authorization": ["accessToken": "Bearer \(key)"],
            "audioEncoding": "PCM_16KHZ", "mode": "PUSH_TO_TALK",
            "model": "muse-voice-transcribe-1.0", "partialMode": "CUMULATIVE",
            "emitAudioProgress": false
        ]
        if bilingual { request["languageBias"] = ["English", "Hindi"] }
        let payload = try JSONSerialization.data(withJSONObject: request)
        try await socket.send(.string(String(decoding: payload, as: UTF8.self)))
        guard !stopped else { throw CancellationError() }
        let reply = try await receive()
        guard !stopped, reply.type == nil, reply.sessionId?.isEmpty == false else {
            throw URLError(.userAuthenticationRequired)
        }
    }

    private func receive() async throws -> Reply {
        let json = try await socket.receive()
        return try JSONDecoder().decode(Reply.self, from: Data(json.utf8))
    }

    /// Validate only the connection. Never open the microphone for a key check.
    func check(key: String) async -> Bool {
        defer { cancel() }
        guard !stopped, !Task.isCancelled else { return false }
        armTimeout()
        do {
            try await connect(key: key, bilingual: false)
            return !Task.isCancelled && !stopped
        } catch { return false }
    }

    func start(key: String, bilingual: Bool, frames: @escaping Frames, preview: @escaping (String) -> Void) {
        guard !stopped, writer == nil else { return }
        armTimeout()
        writer = Task { [weak self] in
            guard let self, !self.stopped else { return }
            do {
                try await self.connect(key: key, bilingual: bilingual)
                if self.endFrame == nil { self.deadline?.cancel() }
                self.reader = Task { await self.readEvents(preview: preview) }
                try await self.sendAudio(frames)
            } catch { self.cancel() }
        }
    }

    /// The same main-actor turn that stops capture fixes the exact sample
    /// count. Drain the final short packet and wait for a definitive reply.
    func finish(sampleCount: Int) {
        guard !stopped, endFrame == nil else { return }
        endFrame = sampleCount
        armTimeout()
    }

    func result() async -> String? {
        if stopped { return text }
        guard endFrame != nil, waiter == nil else { return nil }
        return await withCheckedContinuation { waiter = $0 }
    }

    func cancel() { stop(with: nil) }

    private func armTimeout() {
        deadline?.cancel()
        deadline = Task { [weak self, timeout] in
            do { try await Task.sleep(for: timeout) } catch { return }
            self?.cancel()
        }
    }

    private func stop(with result: String?) {
        guard !stopped else { return }
        stopped = true
        text = result
        deadline?.cancel()
        writer?.cancel()
        reader?.cancel()
        socket.close()
        waiter?.resume(returning: result)
        waiter = nil
    }

    private func sendAudio(_ frames: Frames) async throws {
        let clock = ContinuousClock()
        var offset = 0
        while !stopped {
            if let endFrame, offset == endFrame {
                endSent = true
                try await socket.send(.string(#"{"type":"endStream"}"#))
                return
            }
            // 80 ms of mono 16 kHz. Bound the next send even when the
            // connection took time to open. Never burst a buffered file.
            let limit = min(1_280, endFrame.map { $0 - offset } ?? 1_280)
            guard limit > 0, let samples = frames(offset, limit), samples.count <= limit else {
                throw URLError(.dataLengthExceedsMaximum)
            }
            if samples.count < limit {
                guard endFrame == nil else { throw URLError(.dataNotAllowed) }
                try await Task.sleep(for: .milliseconds(20))
                continue
            }
            let next = clock.now.advanced(by: .milliseconds(76))
            try await socket.send(.data(Self.pcm(samples)))
            offset += samples.count
            if offset != endFrame { try await clock.sleep(until: next) }
        }
    }

    nonisolated static func pcm(_ samples: [Float]) -> Data {
        let words = samples.map { sample -> Int16 in
            guard sample.isFinite else { return 0 }
            return Int16(clamping: Int((min(1, max(-1, sample)) * 32_768).rounded())).littleEndian
        }
        return words.withUnsafeBytes { Data($0) }
    }

    private func readEvents(preview: (String) -> Void) async {
        do {
            while !stopped {
                let event = try await receive()
                guard !stopped else { return }
                switch event.type {
                case "transcript":
                    guard let value = event.transcript else { cancel(); return }
                    if event.final == true {
                        let final = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard endSent, !final.isEmpty else { cancel(); return }
                        stop(with: final)
                        return
                    }
                    if endFrame == nil { preview(value) }
                case "error", nil: cancel(); return
                default: continue // progress and future event types
                }
            }
        } catch { cancel() }
    }
}
