import Foundation

// No real credential, microphone or network. Drive the production owner and
// stream with server frames matching the documented push-to-talk protocol.
enum Keychain {
    static var museKey: String? { fatalError("live Keychain read") }
    static func setMuseKey(_ key: String?) -> Bool { fatalError("live Keychain write") }
}

@MainActor private final class FakeSocket: MuseSocket {
    var sent: [String] = []
    var bytes = Data()
    var closed = false
    var ack: String? = #"{"sessionId":"test"}"#
    var final: String? = #"{"type":"transcript","transcript":"Final words.","final":true}"#
    var respondEarly = false
    var disconnect = false
    var queue: [String] = []
    var pending: CheckedContinuation<String, Error>?

    func send(_ frame: URLSessionWebSocketTask.Message) async throws {
        precondition(!closed, "write after cancellation")
        switch frame {
        case .string(let s):
            sent.append(s)
            if sent.count == 1 {
                if let ack { reply(ack) }
            } else {
                precondition(s == #"{"type":"endStream"}"# && sent.count == 2)
                if let final { reply(final) }
            }
        case .data(let d):
            precondition(sent.count == 1 && d.count <= 2560)
            if disconnect { throw URLError(.networkConnectionLost) }
            bytes.append(d)
            if respondEarly { reply(final!); return }
            reply(#"{"type":"audioProgress","audioProcessedMs":80}"#)
            reply(#"{"type":"transcript","final":false,"transcript":"draft"}"#)
            reply(#"{"type":"transcript","final":false,"transcript":"revised draft"}"#)
        @unknown default: fatalError()
        }
    }
    func reply(_ s: String) {
        if let pending {
            self.pending = nil
            pending.resume(returning: s)
        } else { queue.append(s) }
    }
    func receive() async throws -> String {
        guard !closed else { throw URLError(.cancelled) }
        if !queue.isEmpty { return queue.removeFirst() }
        return try await withCheckedThrowingContinuation { pending = $0 }
    }
    func close() {
        precondition(!closed)
        closed = true
        pending?.resume(throwing: URLError(.cancelled))
        pending = nil
    }
}

@main @MainActor struct MuseContracts {
    static func main() async throws {
        let suite = "test.openvoiceflow.\(UUID())"
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        var key: String?
        var writable = true
        var sockets: [FakeSocket] = []
        var shouldAck = true
        let owner = MuseDictation(defaults: prefs, read: { key }, write: { newKey in
            if writable { key = newKey }
            return writable
        }, makeStream: {
            let socket = FakeSocket()
            if !shouldAck { socket.ack = nil }
            sockets.append(socket)
            return MuseStream(socket: socket, timeout: .milliseconds(600))
        })
        let id = UUID()
        let samples: [Float] = [-1, 0.5, 1, .nan, -.infinity] + Array(repeating: 0, count: 1301)
        let frames: MuseStream.Frames = { offset, limit in Array(samples.dropFirst(offset).prefix(limit)) }
        precondition(MuseStream.pcm(Array(samples.prefix(5))) == Data([0,128,0,64,255,127,0,0,0,0]))
        precondition(owner.consent == nil && !owner.hasKey && !owner.bilingual)
        precondition(!owner.begin(id: id, captured: nil, frames: frames, preview: { _ in }))
        precondition(sockets.isEmpty)
        writable = false
        await owner.enable("synthetic")
        precondition(owner.consent == nil && key == nil)
        writable = true
        await owner.enable("synthetic")
        let token = owner.consent!
        precondition(key == "synthetic" && owner.hasKey && sockets.last!.bytes.isEmpty && sockets.last!.closed)
        precondition(!prefs.dictionaryRepresentation().values.contains(where: { $0 as? String == "synthetic" }))
        precondition(!owner.begin(id: id, captured: nil, frames: frames, preview: { _ in }))
        owner.bilingual = true
        var partials = [String]()
        precondition(owner.begin(id: id, captured: token, frames: frames, preview: { partials.append($0) }))
        let live = sockets.last!
        for _ in 0..<100 where partials.count < 2 { try await Task.sleep(for: .milliseconds(2)) }
        precondition(partials == ["draft", "revised draft"] && live.bytes.count == 2560)
        let request = try JSONSerialization.jsonObject(with: Data(live.sent[0].utf8)) as! [String: Any]
        precondition(request["languageBias"] as? [String] == ["English", "Hindi"])
        precondition(request["audioEncoding"] as? String == "PCM_16KHZ")
        precondition(request["model"] as? String == "muse-voice-transcribe-1.0")
        precondition(request["mode"] as? String == "PUSH_TO_TALK")
        precondition((request["authorization"] as? [String:String])?["accessToken"] == "Bearer synthetic")
        precondition(request["keywords"] == nil && request["context"] == nil)
        owner.finish(sampleCount: samples.count)
        let foreign = await owner.finalText(for: UUID())
        let text = await owner.finalText(for: id)
        let again = await owner.finalText(for: id)
        precondition(foreign == nil && text == "Final words." && again == nil)
        precondition(live.closed && live.sent.count == 2 && live.bytes == MuseStream.pcm(samples))
        print("PASS: consent, separate saved key, language hints, cumulative previews, final packet and exactly one result")

        for mode in ["no ack", "auth error", "offline", "timeout", "bad JSON", "empty", "error", "short read", "early final"] {
            let socket = FakeSocket()
            switch mode {
            case "no ack": socket.ack = nil
            case "auth error": socket.ack = #"{"type":"error","sessionId":"abc"}"#
            case "offline": socket.disconnect = true
            case "timeout": socket.final = nil
            case "bad JSON": socket.final = "{"
            case "empty": socket.final = #"{"type":"transcript","transcript":"  ","final":true}"#
            case "error": socket.final = #"{"type":"error","message":"private"}"#
            case "early final": socket.respondEarly = true
            default: break
            }
            let session = MuseStream(socket: socket, timeout: .milliseconds(220))
            session.start(key: "fake", bilingual: false, frames: frames, preview: { _ in })
            session.finish(sampleCount: samples.count + (mode == "short read" ? 1 : 0))
            let answer = await session.result()
            precondition(answer == nil && socket.closed, mode)
            if mode == "no ack" || mode == "auth error" { precondition(socket.bytes.isEmpty) }
        }
        precondition(owner.begin(id: id, captured: token, frames: frames, preview: { _ in }))
        let abandoned = sockets.last!
        abandoned.final = nil
        owner.finish(sampleCount: samples.count)
        let waiting = Task { await owner.finalText(for: id) }
        try await Task.sleep(for: .milliseconds(20))
        owner.disable()
        abandoned.reply(#"{"type":"transcript","final":true,"transcript":"late"}"#)
        let late = await waiting.value
        precondition(late == nil && abandoned.closed && owner.consent == nil)
        await owner.enable("")
        precondition(owner.consent != token && owner.consent != nil)
        precondition(!owner.begin(id: id, captured: token, frames: frames, preview: { _ in }))
        owner.disable(removeKey: true)
        precondition(key == nil && !owner.hasKey)
        shouldAck = false
        let checking = Task { await owner.enable("new") }
        for _ in 0..<100 where !owner.checking { await Task.yield() }
        owner.disable()
        await checking.value
        precondition(owner.consent == nil && sockets.last!.closed && key == nil)
        print("PASS: stalled setup, connection failure, invalid/early finals, superseded takes, revocation and key removal")

        let first: [Float] = Array(repeating: 0.04, count: 16_000) + Array(repeating: 0, count: 8_000)
        let tail: [Float] = Array(repeating: 0.02, count: 16_000)
        var progress = LocalSpeechProgress()
        progress.observe("First.", samples: first, end: first.count + 1, language: "en")
        precondition(progress.through == 0)
        progress.observe("First.", samples: Array(first.prefix(21000)), end: 21000, language: "en")
        progress.observe("First.", samples: first, end: first.count, language: "en")
        precondition(progress.through == first.count)
        let onlyPrefix = try await progress.finish(first) { _ in fatalError("unnecessary second decode") }
        precondition(onlyPrefix == "First.")
        var sizes = [Int]()
        let joined = try await progress.finish(first + tail) { buffer in
            precondition(buffer == tail); return "Second."
        }
        precondition(joined == "First. Second.")
        let fallback = try await progress.finish(first + tail) { buffer in
            sizes.append(buffer.count); return sizes.count == 1 ? "" : "Whole."
        }
        precondition(sizes == [tail.count, first.count + tail.count] && fallback == "Whole.")
        let brief = try await progress.finish(first + [0.1]) { buffer in
            precondition(buffer.count == first.count + 1); return "One more."
        }
        precondition(brief == "One more.")
        var uncertain = LocalSpeechProgress()
        uncertain.observe("Old.", samples: Array(first.prefix(21000)), end: 21000, language: "en")
        uncertain.observe("Changed.", samples: first, end: first.count, language: "en")
        precondition(uncertain.through == 0)
        print("PASS: stable sentence reuse, no skipped suffixes, incomplete and ambiguous boundaries decode in full")
    }
}
