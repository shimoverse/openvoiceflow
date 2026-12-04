import Foundation

@main struct CloudRewriteGateContracts {
    static func main() {
        var gate = CloudRewriteGate()
        var settings = Settings()
        settings.shareAnalytics = false

        let old = gate.begin(.openai, settings: &settings)
        precondition(settings.backend == .none && settings.pausedCloudBackend == .openai,
                     "selecting a cloud provider must keep cleanup off until its key/model test succeeds")
        let latest = gate.begin(.groq, settings: &settings)
        precondition(gate.finish(.openai, epoch: old, failure: nil, keyStored: true, settings: &settings) == nil)
        precondition(settings.backend == .none && settings.pausedCloudBackend == .groq,
                     "an older successful validation must not turn on the wrong provider")

        let creditIssue = gate.finish(.groq, epoch: latest, failure: .insufficientCredits,
                                      keyStored: false, settings: &settings)
        precondition(settings.backend == .none && settings.pausedCloudBackend == .groq &&
                     settings.pausedCloudReason == RewriteFailure.insufficientCredits.rawValue &&
                     !settings.shareAnalytics, "a credit failure must pause cleanup without losing privacy choices")
        precondition(creditIssue?.title.contains("credits") == true &&
                     creditIssue?.guidance.contains("billing") == true &&
                     creditIssue?.guidance.contains("same key") == true &&
                     creditIssue?.paused == true, "credit recovery must say what failed and how to fix it")

        let retry = gate.begin(.groq, settings: &settings)
        precondition(gate.finish(.groq, epoch: retry, failure: nil, keyStored: true, settings: &settings) == nil)
        precondition(settings.backend == .groq && settings.pausedCloudBackend == nil &&
                     settings.pausedCloudReason == nil, "rechecking the same key after adding credits must re-enable cleanup")
        let recheck = gate.begin(.groq, settings: &settings)
        let timedOut = gate.finish(.groq, epoch: recheck, failure: .timeout, keyStored: true,
                                   previouslyValidated: true, settings: &settings)
        precondition(timedOut?.paused == false && settings.backend == .groq && settings.pausedCloudBackend == nil,
                     "a temporary check failure must not strand an already working provider off")
        let active = gate.epoch
        let transient = gate.failDuringRewrite(.rateLimited, backend: .groq, epoch: active, settings: &settings)
        precondition(transient?.title.contains("rate") == true && transient?.paused == false &&
                     settings.backend == .groq, "a temporary rate limit must explain raw fallback without disabling future rewrites")
        let oddResponse = gate.failDuringRewrite(.malformedResponse, backend: .groq, epoch: active, settings: &settings)
        precondition(oddResponse?.paused == false && settings.backend == .groq,
                     "one malformed model response must use raw for that take without disabling a working key")
        let rejected = gate.failDuringRewrite(.suspiciousOutput, backend: .groq, epoch: active, settings: &settings)
        precondition(rejected?.paused == false && settings.backend == .groq &&
                     rejected?.title == "AI cleanup skipped",
                     "one rejected rewrite must keep cleanup on and use a calm one-take fallback label")
        let keyIssue = gate.failDuringRewrite(.invalidKey, backend: .groq, epoch: active, settings: &settings)
        precondition(keyIssue?.paused == true && settings.backend == .none &&
                     settings.pausedCloudBackend == .groq, "a rejected key must turn AI cleanup off after raw delivery")
        let oldFailure = gate.epoch
        let newProvider = gate.begin(.openai, settings: &settings)
        precondition(gate.finish(.openai, epoch: newProvider, failure: nil, keyStored: true, settings: &settings) == nil)
        precondition(gate.failDuringRewrite(.invalidKey, backend: .groq, epoch: oldFailure,
                                            settings: &settings) == nil && settings.backend == .openai,
                     "a delayed failure from the old provider cannot pause a newer validated choice")

        let stale = gate.begin(.openrouter, settings: &settings)
        _ = gate.begin(.none, settings: &settings)
        precondition(gate.finish(.openrouter, epoch: stale, failure: nil, keyStored: true, settings: &settings) == nil)
        precondition(settings.backend == .none && settings.pausedCloudBackend == nil,
                     "turning cleanup Off must defeat any in-flight validation")

        let fresh = gate.begin(.openai, settings: &settings)
        let storageIssue = gate.finish(.openai, epoch: fresh, failure: nil, keyStored: false, settings: &settings)
        precondition(storageIssue?.reason.rawValue == "storageUnavailable" && settings.backend == .none,
                     "a network success must not enable a key that Keychain failed to save")
        print("PASS: cloud setup is off until validated, persistent failures pause, transient failures explain, retries recover, stale results cannot enable")
    }
}
