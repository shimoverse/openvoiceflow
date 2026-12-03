import Foundation

/// Only fixed, product-authored copy reaches the recovery UI. Never render
/// provider error messages: they can echo private dictation or credentials.
struct RewriteRecoveryIssue: Identifiable, Equatable {
    let id = UUID()
    let backend: Backend
    let reason: RewriteFailure
    let paused: Bool

    private var provider: String {
        switch backend {
        case .openai: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .groq: return "Groq"
        case .openrouter: return "OpenRouter"
        case .ollama: return "Ollama"
        case .onDevice: return "Apple on-device"
        case .none: return "AI cleanup"
        }
    }
    var title: String {
        switch reason {
        case .missingKey: return "API key needed"
        case .invalidKey: return "API key rejected"
        case .accessDenied: return "Provider access denied"
        case .insufficientCredits: return "API credits unavailable"
        case .invalidModel: return "Selected model unavailable"
        case .badRequest: return "Provider rejected the selected request"
        case .rateLimited: return "Provider rate limit"
        case .timeout: return "Rewrite timed out"
        case .malformedResponse: return "Unexpected provider response"
        case .storageUnavailable: return "Could not save API key"
        case .suspiciousOutput: return "Rewrite not safe to use"
        case .contextOverflow: return "Dictation too long to rewrite"
        default: return "AI rewrite unavailable"
        }
    }
    var guidance: String {
        let action: String
        switch reason {
        case .missingKey, .invalidKey:
            action = "Enter or replace the \(provider) API key, then check it again."
        case .accessDenied:
            action = "Check \(provider) account access, key permissions and region, then check again."
        case .insufficientCredits:
            action = "Check credits or billing in your \(provider) account, then check the same key again. OpenVoiceFlow will not add credits or change billing."
        case .invalidModel:
            action = "Choose an available \(provider) model in AI Cleanup settings, then check again. You may keep the same key."
        case .badRequest:
            action = "Check the selected \(provider) model and account settings, then check again. Your original words were retained."
        case .malformedResponse:
            action = "Check the selected model or provider status, then check again."
        case .storageUnavailable:
            action = "Unlock your Mac's Keychain and re-enter the key; it was not enabled."
        case .rateLimited:
            action = "Check your provider's usage limits or try again later."
        case .timeout, .providerError:
            action = "Check your connection and the provider's status, then try again."
        case .suspiciousOutput:
            action = "The rewrite changed or added details, so your original words were used. Try another model or style if it keeps happening."
        case .contextOverflow:
            action = "Use a shorter take or less reference context, then try again."
        case .unavailable:
            action = "Check that this model is available on your Mac or that its local service is running."
        case .off, .cancelled:
            action = "Your original words are still available."
        }
        return "\(action) \(paused ? "AI cleanup is off until a check succeeds; raw dictation still works." : "AI cleanup stays on; this take used your original words.")"
    }
}

extension RewriteFailure {
    var pausesCloud: Bool {
        switch self {
        case .missingKey, .invalidKey, .accessDenied, .insufficientCredits, .invalidModel, .badRequest,
             .storageUnavailable: return true
        default: return false
        }
    }
}

/// Pure transition owner. AppController performs the async request and persists
/// Settings; generations keep stale probes and old takes from changing a newer
/// provider/key choice.
struct CloudRewriteGate {
    private(set) var epoch = 0

    @discardableResult
    mutating func begin(_ backend: Backend, settings: inout Settings) -> Int {
        epoch += 1
        if backend.needsAPIKey {
            settings.backend = .none
            settings.pausedCloudBackend = backend
        } else {
            settings.backend = backend
            settings.pausedCloudBackend = nil
        }
        settings.pausedCloudReason = nil
        return epoch
    }

    mutating func finish(_ backend: Backend, epoch request: Int, failure: RewriteFailure?,
                         keyStored: Bool, previouslyValidated: Bool = false,
                         settings: inout Settings) -> RewriteRecoveryIssue? {
        guard request == epoch, settings.backend == .none, settings.pausedCloudBackend == backend else { return nil }
        let reason = failure ?? (keyStored ? nil : .storageUnavailable)
        if let reason {
            if previouslyValidated && keyStored && !reason.pausesCloud {
                settings.backend = backend
                settings.pausedCloudBackend = nil
                settings.pausedCloudReason = nil
                return RewriteRecoveryIssue(backend: backend, reason: reason, paused: false)
            }
            settings.pausedCloudReason = reason.rawValue
            return RewriteRecoveryIssue(backend: backend, reason: reason, paused: true)
        }
        settings.pausedCloudBackend = nil
        settings.pausedCloudReason = nil
        settings.backend = backend
        return nil
    }

    mutating func failDuringRewrite(_ reason: RewriteFailure, backend: Backend, epoch request: Int,
                                    settings: inout Settings) -> RewriteRecoveryIssue? {
        guard request == epoch, backend.needsAPIKey, settings.backend == backend,
              reason != .off, reason != .cancelled else { return nil }
        let paused = reason.pausesCloud
        if paused {
            settings.backend = .none
            settings.pausedCloudBackend = backend
            settings.pausedCloudReason = reason.rawValue
        }
        return RewriteRecoveryIssue(backend: backend, reason: reason, paused: paused)
    }
}
