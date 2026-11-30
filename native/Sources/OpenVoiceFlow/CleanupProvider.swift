import Foundation

/// Cleans up a raw transcript (removes fillers, fixes grammar, applies style).
/// Mirrors the Python `llm/` backends but with async/await `URLSession`.
///
/// `context` is the personal-context fragment (profile + dictionary + snippet
/// hints) is sent as untrusted user data, never as trusted instructions.
protocol CleanupProvider {
    func cleanup(_ raw: String, style: Settings.Style, context: String, mode: RewriteMode) async throws -> String
}

extension CleanupProvider {
    func cleanup(_ raw: String, style: Settings.Style) async throws -> String {
        try await cleanup(raw, style: style, context: "", mode: .humanProse)
    }
}

enum CleanupFactory {
    static func make(_ settings: Settings) -> CleanupProvider {
        let override = settings.cleanupModelOverride.trimmingCharacters(in: .whitespaces)
        switch settings.backend {
        case .none:
            return PassthroughCleanup()
        case .onDevice:
            return NativeRewrite()
        case .ollama:
            return OllamaCleanup(model: override.isEmpty ? "llama3.2" : override)
        default:
            let key = Keychain.key(for: settings.backend) ?? ""
            return OpenAICompatibleCleanup(backend: settings.backend, apiKey: key, modelOverride: override)
        }
    }

    /// The default model id used when the user hasn't set an override — shown as
    /// the placeholder in the "Model (advanced)" field so they can see/replace it.
    static func defaultModel(for backend: Backend) -> String {
        switch backend {
        case .openrouter: return "google/gemma-4-31b-it"
        case .openai: return "gpt-4o-mini"
        case .groq: return "llama-3.1-8b-instant"
        case .anthropic: return "claude-3-5-haiku-20241022"
        case .ollama: return "llama3.2"
        case .onDevice: return "Apple system model"
        case .none: return ""
        }
    }
}

/// backend == none → raw whisper output, no network.
struct PassthroughCleanup: CleanupProvider {
    func cleanup(_ raw: String, style: Settings.Style, context: String, mode: RewriteMode) async throws -> String { throw RewriteFailure.off }
}

/// Response body cap — a cleanup reply is a few KB; this bounds a hostile or
/// buggy endpoint (see the Python audit's response-size finding).
private let maxResponseBytes = 16 * 1024 * 1024

/// OpenAI-compatible chat completions (OpenRouter/OpenAI/Groq) and Anthropic.
struct OpenAICompatibleCleanup: CleanupProvider {
    let backend: Backend
    let apiKey: String
    /// Empty ⇒ the provider's default model (CleanupFactory.defaultModel).
    var modelOverride: String = ""
    var transport: (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }

    private var endpoint: URL {
        switch backend {
        case .openrouter: return URL(string: "https://openrouter.ai/api/v1/chat/completions")!
        case .openai: return URL(string: "https://api.openai.com/v1/chat/completions")!
        case .groq: return URL(string: "https://api.groq.com/openai/v1/chat/completions")!
        case .anthropic: return URL(string: "https://api.anthropic.com/v1/messages")!
        default: return URL(string: "https://openrouter.ai/api/v1/chat/completions")!
        }
    }

    private var model: String {
        modelOverride.isEmpty ? CleanupFactory.defaultModel(for: backend) : modelOverride
    }

    func cleanup(_ raw: String, style: Settings.Style, context: String, mode: RewriteMode) async throws -> String {
        guard !apiKey.isEmpty else { throw RewriteFailure.missingKey }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let sys = RewriteInstructions.trusted(mode: mode, style: style)
        let input = RewriteInstructions.data(raw: raw, context: context)
        let body: [String: Any]
        if backend == .anthropic {
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            body = [
                "model": model, "max_tokens": 1024, "system": sys,
                "messages": [["role": "user", "content": input]],
            ]
        } else {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            body = [
                "model": model, "temperature": 0.1,
                "messages": [
                    ["role": "system", "content": sys],
                    ["role": "user", "content": input],
                ],
            ]
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await transport(req)
        guard data.count <= maxResponseBytes else { throw RewriteFailure.malformedResponse }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw RewriteFailure.providerError
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw RewriteFailure.malformedResponse }
        let cleaned = backend == .anthropic ? parseAnthropic(json) : parseOpenAI(json)
        guard let cleaned = cleaned?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty else { throw RewriteFailure.malformedResponse }
        return cleaned
    }

    private func parseOpenAI(_ json: [String: Any]?) -> String? {
        (((json?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"]) as? String
    }
    private func parseAnthropic(_ json: [String: Any]?) -> String? {
        ((json?["content"] as? [[String: Any]])?.first?["text"]) as? String
    }
}

/// Fully-local Ollama. Validates the URL is loopback http(s) before use.
struct OllamaCleanup: CleanupProvider {
    let model: String
    var baseURL = "http://localhost:11434"
    var transport: (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }

    func cleanup(_ raw: String, style: Settings.Style, context: String, mode: RewriteMode) async throws -> String {
        guard let url = URL(string: "\(baseURL)/api/generate"),
              (url.scheme == "http" || url.scheme == "https"),
              ["localhost", "127.0.0.1", "[::1]", "::1"].contains(url.host ?? "") else { throw RewriteFailure.providerError }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let prompt = RewriteInstructions.data(raw: raw, context: context)
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "system": RewriteInstructions.trusted(mode: mode, style: style), "prompt": prompt, "stream": false,
            "options": ["temperature": 0.1],
        ])
        let (data, response) = try await transport(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw RewriteFailure.providerError }
        guard data.count <= maxResponseBytes,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let resp = json["response"] as? String else { throw RewriteFailure.malformedResponse }
        guard let value = resp.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty else { throw RewriteFailure.malformedResponse }
        return value
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
