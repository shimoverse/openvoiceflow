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
        case .anthropic: return "claude-haiku-5-5"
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
        var body: [String: Any]
        if backend == .anthropic {
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            body = [
                "model": model, "max_tokens": 1024, "system": sys,
                "messages": [["role": "user", "content": input]],
            ]
            if model == "claude-haiku-5-5" {
                // Adaptive thinking shares the output budget; rewriting needs only light effort.
                body["output_config"] = ["effort": "low"]
                body["max_tokens"] = 2048
            }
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
        guard let http = response as? HTTPURLResponse else { throw RewriteFailure.providerError }
        guard (200..<300).contains(http.statusCode) else { throw Self.classify(http.statusCode, data: data) }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw RewriteFailure.malformedResponse }
        let cleaned = backend == .anthropic ? parseAnthropic(json) : parseOpenAI(json)
        guard let cleaned = cleaned?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty else { throw RewriteFailure.malformedResponse }
        return cleaned
    }

    /// An explicit key-entry/Retry probe. It uses the selected model and a
    /// fixed, harmless input—not dictation or personal context. Providers may
    /// bill a few tokens; callers must not run this on every keystroke/launch.
    func validateConfiguration() async -> RewriteFailure? {
        guard !apiKey.isEmpty else { return .missingKey }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any]
        if backend == .anthropic {
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            body = ["model": model, "max_tokens": 8, "system": "Reply with OK.",
                    "messages": [["role": "user", "content": "OK"]]]
        } else {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            body = ["model": model, "max_tokens": 8,
                    "messages": [["role": "user", "content": "Reply with OK."]]]
        }
        do {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await transport(req)
            guard data.count <= maxResponseBytes else { return .malformedResponse }
            guard let http = response as? HTTPURLResponse else { return .providerError }
            guard (200..<300).contains(http.statusCode) else { return Self.classify(http.statusCode, data: data) }
            guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .malformedResponse }
            // A very small output budget can legitimately truncate the reply.
            // HTTP success plus the provider's response envelope proves this key,
            // account and selected model accepted the request—not rewrite quality.
            if backend == .anthropic {
                guard json["content"] is [[String: Any]] else { return .malformedResponse }
            } else {
                guard json["choices"] is [[String: Any]] else { return .malformedResponse }
            }
            return nil
        } catch is CancellationError { return .cancelled }
        catch let reason as RewriteFailure { return reason }
        catch let error as URLError where error.code == .timedOut { return .timeout }
        catch { return .providerError }
    }

    private func parseOpenAI(_ json: [String: Any]?) -> String? {
        (((json?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"]) as? String
    }
    private func parseAnthropic(_ json: [String: Any]?) -> String? {
        guard json?["stop_reason"] as? String == "end_turn",
              let blocks = json?["content"] as? [[String: Any]] else { return nil }
        let text = blocks.compactMap { block -> String? in
            guard block["type"] as? String == "text" else { return nil }
            return block["text"] as? String
        }.joined()
        return text.nilIfEmpty
    }
    /// Interpret only bounded provider error *codes*, never a freeform error
    /// message that could echo a key, dictated text, or account details.
    private static func classify(_ status: Int, data: Data) -> RewriteFailure {
        let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let error = payload?["error"] as? [String: Any]
        let declaredCode = error?["code"] as? String
        let rawCode = (declaredCode?.isEmpty == false ? declaredCode : nil) ?? (error?["type"] as? String) ?? ""
        let code = rawCode.count <= 64 ? rawCode.lowercased() : ""
        let creditCodes = ["insufficient_quota", "insufficient_credits", "credits_exhausted", "payment_required"]
        if status == 402 || ([403, 429].contains(status) && creditCodes.contains(code)) {
            return .insufficientCredits
        }
        switch status {
        case 401: return .invalidKey
        case 403: return .accessDenied
        case 404: return .invalidModel
        case 429: return .rateLimited
        case 400 where ["model_not_found", "model_unavailable", "invalid_model", "model_deprecated"].contains(code):
            return .invalidModel
        case 400: return .badRequest
        default: return .providerError
        }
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
