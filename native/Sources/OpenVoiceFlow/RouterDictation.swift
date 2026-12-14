import Foundation
import Combine

private final class NoSpeechRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum RouterSpeechAPI {
    // https://openrouter.ai/docs/guides/overview/multimodal/stt
    static func body(for samples: [Float]) throws -> Data {
        guard !samples.isEmpty, samples.count <= 600 * 16_000 else { throw URLError(.dataLengthExceedsMaximum) }
        let bytes = UInt32(samples.count * 2)
        var wav = Data()
        func number<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) }
        }
        wav.append(contentsOf: "RIFF".utf8)
        number(bytes + 36)
        wav.append(contentsOf: "WAVEfmt ".utf8)
        number(UInt32(16)); number(UInt16(1)); number(UInt16(1))
        number(UInt32(16_000)); number(UInt32(32_000)); number(UInt16(2)); number(UInt16(16))
        wav.append(contentsOf: "data".utf8)
        number(bytes)
        wav.append(MuseStream.pcm(samples))
        return try JSONSerialization.data(withJSONObject: [
            "model": "meta/muse-voice-transcribe-1.0",
            "input_audio": ["format":"wav","data":wav.base64EncodedString()]
        ])
    }

    static func perform(key: String, samples: [Float]?) async throws -> Data {
        let endpoint = samples == nil ? "key" : "audio/transcriptions"
        var request = URLRequest(url: URL(string:"https://openrouter.ai/api/v1/\(endpoint)")!)
        request.setValue("Bearer \(key)",forHTTPHeaderField:"Authorization")
        if let samples {
            request.httpMethod = "POST"
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.httpBody = try body(for: samples)
        }
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = samples == nil ? 6 : 20
        let session = URLSession(configuration: config, delegate: NoSpeechRedirects(), delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let (data, reply) = try await session.data(for: request)
        guard (reply as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}

@MainActor final class RouterDictation: ObservableObject {
    private static let optIn = "routerSpeechConsent"
    @Published private(set) var consent: UUID?
    @Published private(set) var checking = false
    @Published private(set) var message: String?
    private let prefs: UserDefaults
    private let read: () -> String?
    private let write: (String?) -> Bool
    private let request: (String, [Float]?) async throws -> Data
    private var validation: UUID?
    private var transfer: Task<String?,Never>?

    init(prefs: UserDefaults = .standard, read: @escaping () -> String? = { Keychain.routerSpeechKey },
         write: @escaping (String?) -> Bool = Keychain.setRouterSpeechKey,
         request: @escaping (String,[Float]?) async throws -> Data = RouterSpeechAPI.perform) {
        self.prefs = prefs
        self.read = read
        self.write = write
        self.request = request
        consent = prefs.string(forKey: Self.optIn).flatMap(UUID.init(uuidString:))
    }

    func enable(_ draft: String) async {
        guard !checking, consent == nil, !Task.isCancelled else { return }
        let newKey = draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let key = newKey.isEmpty ? read() : newKey, !key.isEmpty, !key.contains(where:\.isWhitespace) else {
            message = "Enter an OpenRouter key."
            return
        }
        let token = UUID()
        validation = token
        checking = true
        message = "Checking your key without audio…"
        let data = try? await request(key, nil)
        guard token == validation else { return }
        validation = nil
        checking = false
        guard !Task.isCancelled, let data,
              let reply = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              reply["data"] is [String:Any] else {
            message = "Key check failed. Transcription stays local."
            return
        }
        guard newKey.isEmpty || (write(key) && read() == key) else {
            message = "Keychain couldn’t save the key. Transcription stays local."
            return
        }
        message = nil
        prefs.set(token.uuidString,forKey:Self.optIn)
        consent = token
    }

    func cancel() {
        transfer?.cancel()
        transfer = nil
    }

    func disable(removeKey: Bool = false) {
        cancel()
        validation = nil
        checking = false
        consent = nil
        prefs.removeObject(forKey: Self.optIn)
        message = removeKey && !write(nil) ? "Couldn’t remove the saved key." : nil
    }

    func transcribe(_ samples:[Float], captured: UUID?) async -> String? {
        guard let captured, captured == consent, !Task.isCancelled, !samples.isEmpty else { return nil }
        guard let key = read(), !key.isEmpty else {
            disable()
            message = "OpenRouter key missing. Using local transcription."
            return nil
        }
        cancel()
        let task = Task<String?,Never> { [weak self] in
            guard let self, self.consent == captured, !Task.isCancelled else { return nil }
            struct Response: Decodable { let text: String }
            guard let data = try? await self.request(key, samples),
                  let result = try? JSONDecoder().decode(Response.self, from:data),
                  !Task.isCancelled else { return nil }
            let text = result.text.trimmingCharacters(in:.whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        transfer = task
        let text = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        guard !task.isCancelled, !Task.isCancelled, consent == captured else { return nil }
        transfer = nil
        message = text == nil ? "No final transcript. Used this Mac. Check your key, credit and network." : nil
        return text
    }
}