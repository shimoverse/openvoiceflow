#!/usr/bin/env python3
"""Exercise production offer and onboarding controller methods offline.

A held transfer completes even after cancellation, forcing the production
code to reject stale completions. No app, model, microphone or user state.
"""
import subprocess
import sys
import tempfile
from pathlib import Path

native = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]


def source(name):
    return (native / "Sources/OpenVoiceFlow" / f"{name}.swift").read_text()


def section(text, start, end):
    pos = text.index(start)
    return text[pos:text.index(end, pos)]


def declaration(text, start):
    return section(text, start, "\n}") + "\n}"


controller = source("AppController")
model = source("LocalModel")
# Simulate an eligible Mac independently of the test runner and bundled helper.
model = model.replace(section(model, "    var available: Bool {", "    static var helper:"),
                      "    var available: Bool { true }\n")
model = model.replace(section(model, "    static var freeBytes:", "    static var hasParakeetSpace:"),
                      "    static var freeBytes: Int64 { 7_000_000_000 }\n")

swift = "\n".join([
    "import Combine\nimport Foundation",
    model,
    source("DiscoveryState"),
    declaration(source("LocalModelFiles"), "enum LocalSpeechError"),
    declaration(source("WhistleEngine"), "enum WhistleError"),
    declaration(controller, "@MainActor\nfinal class ModelPreparationStatus"),
    """
extension ModelPreparationStatus {
    // Keep a handle to await the old completion even after cancel() clears it.
    var pendingTask: Task<Void, Never> { task! }
}
actor Gate {
    static let shared = Gate()
    var pending: [String: CheckedContinuation<Void, Error>] = [:]
    func transfer(_ id: String) async throws {
        try await withCheckedThrowingContinuation { pending[id] = $0 }
    }
    func wait(_ id: String) async {
        while pending[id] == nil { await Task.yield() }
    }
    func finish(_ id: String, fail: Bool = false) {
        let transfer = pending.removeValue(forKey: id)!
        if fail { transfer.resume(throwing: LocalSpeechError.integrity) }
        else { transfer.resume() }
    }
}
actor Transcriber {
    let model: String
    init(model: String) { self.model = model }
    typealias DownloadProgressObserver = @Sendable (Int64, Int64) -> Void
    func downloadSelectedModel(_ id: String, progress: DownloadProgressObserver) async throws {
        progress(1, 10)
        try await Gate.shared.transfer(id)
        progress(10, 10)
    }
    func isReady(for id: String) -> Bool { id == model }
}
struct Meeting {
    var isRecording = false, isTranscribing = false, isFinalizing = false
    var notesGenerationID: UUID?
}
struct Settings {
    var didOnboard = true, settingsLoadFailed = false, shareAnalytics = true, canSave = true
    var language = "en", whisperModel = LocalModel.turbo.id
    func save(requiringSettingsWrite: Bool) -> Bool { requiringSettingsWrite && canSave }
}
struct Tools { var mixed = false }
struct Service { var consent: Int?; var isDeleting = false, storageFailed = false }
@MainActor final class UsageCounters {
    """,
    section(source("UsageCounters"), "    enum Event:", "    private static let fileName"),
    """
    var events: [Event] = []
    var storageFailed = false
    func record(_ event: Event) { events.append(event) }
}
@MainActor final class AppController {
    var transcriber = Transcriber(model: LocalModel.turbo.id)
    var settings = Settings(), tools = Tools(), meetingStore = Meeting()
    var meetingOperation = false, isRecording = false, isWorking = false
    var replaying = false, privateMode = false, needsResultReviewBeforeUpdate = false
    var isExistingInstall = true, modelSelectionGeneration = 0, swaps = 0
    var muse = Service(), router = Service(), analyticsClient = Service(), analyticsIdentity = Service()
    let usageCounters = UsageCounters()
    let modelPreparation = ModelPreparationStatus()
    var lastError: String?
    func invalidateDictation() { swaps += 1 }
    func selectModel(_ name: String) async throws -> Int { fatalError("Unexpected eager selection") }
    func isModelReady(_ name: String, generation: Int) async -> Bool { fatalError() }
    func prepareModelForOnboarding(_ name: String, generation: Int,
        progress: @escaping Transcriber.DownloadProgressObserver) async throws { fatalError() }
    """,
    section(controller, "    func recordDiscovery(", "    // MARK: listening lifecycle"),
    section(controller, "    func prepareOnboardingChoice(", "    /// Onboarding's engine choice."),
    """
}

@main struct Tests {
    @MainActor static func main() async {
        let gate = Gate.shared
        let model = LocalModel.parakeet.id, prior = LocalModel.turbo.id, other = LocalModel.qwen.id
        for test in ["success", "cancel", "failure", "superseded", "recording", "transcribing",
                     "finalizing", "language", "mixed", "save", "muse", "router", "private",
                     "analytics off", "deleting", "retry after cloud"] {
            let app = AppController(), status = app.modelPreparation
            app.settings.shareAnalytics = test != "analytics off"
            status.choose(model, controller: app, fromOffer: true)
            let transfer = status.pendingTask
            await gate.wait(model)
            precondition(app.settings.whisperModel == prior, test)
            switch test {
            case "cancel": status.cancel()
            case "superseded":
                status.choose(other, controller: app)
                await gate.wait(other)
                await gate.finish(other)
                await status.pendingTask.value
            case "recording": app.isRecording = true
            case "transcribing": app.meetingStore.isTranscribing = true
            case "finalizing": app.meetingStore.isFinalizing = true
            case "language": app.settings.language = "hi"
            case "mixed": app.tools.mixed = true
            case "save": app.settings.canSave = false
            case "muse": app.muse.consent = 1
            case "router": app.router.consent = 1
            case "private": app.privateMode = true
            case "deleting": app.analyticsClient.isDeleting = true
            default: break
            }
            await gate.finish(model, fail: ["failure", "retry after cloud"].contains(test))
            await transfer.value
            if test == "retry after cloud" {
                app.router.consent = 1
                status.retry(controller: app)
                await status.pendingTask.value
            }
            let expected = ["success", "analytics off"].contains(test) ? model :
                test == "superseded" ? other : prior
            let events: [UsageCounters.Event]
            switch test {
            case "success": events = [.offerActivated]
            case "cancel", "superseded", "private", "analytics off", "deleting": events = []
            case "retry after cloud": events = [.offerFailed, .offerFailed]
            default: events = [.offerFailed]
            }
            precondition(app.settings.whisperModel == expected && app.transcriber.model == expected, test)
            precondition(app.swaps == (expected == prior ? 0 : 1) && !status.preparing, test)
            precondition(app.usageCounters.events == events, test)
            if test == "cancel" { precondition(status.target == nil && status.message == nil, test) }
            else { precondition((status.errorDetail != nil) == (expected == prior), test) }
        }

        let app = AppController()
        app.settings.shareAnalytics = false
        app.recordDiscovery(.bellOpened)
        app.settings.shareAnalytics = true
        app.privateMode = true
        app.recordDiscovery(.tipOpened)
        app.privateMode = false
        app.recordDiscovery(.performanceOpened)
        precondition(app.usageCounters.events == [.performanceOpened])

        for test in ["success", "cancel", "failure", "save", "language", "mixed", "changed selection"] {
            let app = AppController()
            let transfer = Task { try await app.prepareOnboardingChoice(.parakeet) { _, _ in } }
            await gate.wait(model)
            switch test {
            case "cancel": transfer.cancel()
            case "save": app.settings.canSave = false
            case "language": app.settings.language = "hi"
            case "mixed": app.tools.mixed = true
            case "changed selection": app.modelSelectionGeneration += 1
            default: break
            }
            await gate.finish(model, fail: test == "failure")
            let result = try? await transfer.value
            let expected = test == "success" ? model : prior
            precondition((result != nil) == (test == "success"), test)
            precondition(app.settings.whisperModel == expected && app.transcriber.model == expected, test)
            precondition(app.swaps == (expected == prior ? 0 : 1), test)
        }
        print("PASS Parakeet upgrade, analytics privacy, onboarding and late completions")
    }
}
    """
])

with tempfile.TemporaryDirectory(prefix="ovf-parakeet-") as directory:
    root = Path(directory)
    harness = root / "ControllerHarness.swift"
    harness.write_text(swift)
    binary = root / "ControllerHarness"
    subprocess.run(["swiftc", "-parse-as-library", "-module-cache-path", str(root / "modules"),
                    str(harness), "-o", str(binary)], check=True, timeout=90)
    subprocess.run([str(binary)], check=True, timeout=15)
