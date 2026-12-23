#!/usr/bin/env python3
"""Exercise the real welcome-screen transfer owner offline, with a held transfer.

The synthetic worker deliberately delivers progress and completion after cancel.
Staging and settings stay in memory. No model, user files or app bundle are used.
"""
import subprocess
import tempfile
from pathlib import Path

sources = Path(__file__).resolve().parents[1] / "Sources/OpenVoiceFlow"
owner = (sources / "OnboardingParakeet.swift").read_text()
models = (sources / "LocalModel.swift").read_text()
app = (sources / "OpenVoiceFlowApp.swift").read_text()
view = (sources / "OnboardingView.swift").read_text()


def block(source, marker):
    """Extract a production event handler without hosting the full SwiftUI app."""
    start = source.index("{", source.index(marker))
    depth = 0
    for i in range(start, len(source)):
        if source[i] == "{":
            depth += 1
        elif source[i] == "}":
            depth -= 1
            if not depth:
                return source[start:i + 1]
    raise AssertionError(f"Unclosed event handler: {marker}")


appear = block(view[view.index("struct OnboardingView:"):], ".onAppear")
pick = block(view[view.index("private var engineCard:"):], "Button")
close = block(app, "func windowWillClose(")

# Inject only the host facts. Run the shipping language and free-space policy.
start = models.index("    static func recommended(language:")
end = models.index("    static func recommended(appleSilicon:", start)
models = models[:start] + """
    @MainActor static func recommended(language: String, mixed: Bool) -> LocalModel {
        recommended(appleSilicon: machine.silicon, helperAvailable: machine.helper,
                    availableBytes: machine.bytes, language: language, mixed: mixed)
    }
""" + models[end:]

fixture = r"""
struct Machine {
    var silicon = true, helper = true
    var bytes: Int64 = 6_000_000_000
}
@MainActor var machine = Machine()
enum LocalSpeechError: Error { case failed }
struct Settings {
    var isNewInstall = true, didOnboard = false, settingsLoadFailed = false
    var whisperModel = LocalModel.parakeet.id, language = "en"
}
@MainActor final class AppController {
    struct Tools { var mixed = false }
    struct Status { var preparing = false }
    enum Event { case onboardingStarted }
    func recordDiscovery(_ event: Event) {}
    var settings = Settings(), tools = Tools(), modelPreparation = Status()
    var modelSelectionGeneration = 0
    var adopted: Transcriber?
    var canSave = true
    func activate(_ candidate: Transcriber, choice: LocalModel,
                  beforeActivation: () throws -> Void = {}) throws {
        precondition(choice == .parakeet && adopted == nil)
        guard canSave else { throw LocalSpeechError.failed }
        try beforeActivation()
        adopted = candidate
    }
}

@MainActor final class ParakeetStaging {
    static var existing = false, attempts = 0, promotions = 0
    static weak var live: ParakeetStaging?
    static func make() throws -> ParakeetStaging? {
        attempts += 1
        guard !existing else { return nil }
        precondition(live == nil, "More than one staging area")
        let stage = ParakeetStaging()
        live = stage
        return stage
    }
    func promote() throws {
        guard !Self.existing else { throw LocalSpeechError.failed }
        Self.promotions += 1
    }
}

@MainActor final class Transfer {
    static let shared = Transfer()
    var started = 0, ready = true
    var held: CheckedContinuation<Void, Error>?
    func download() async throws {
        started += 1
        precondition(held == nil, "Concurrent downloads")
        try await withCheckedThrowingContinuation { held = $0 }
    }
    func finish(failing: Bool) {
        let continuation = held!
        held = nil
        if failing { continuation.resume(throwing: LocalSpeechError.failed) }
        else { continuation.resume() }
    }
}

actor Transcriber {
    typealias DownloadProgressObserver = @Sendable (Int64, Int64) -> Void
    init(model: String) { precondition(model == LocalModel.parakeet.id) }
    func prepareStagedParakeet(in stage: ParakeetStaging,
                               progress: @escaping DownloadProgressObserver) async throws {
        progress(1, 4)
        try await Transfer.shared.download()
        progress(4, 4)
    }
    func isReady(for model: String) async -> Bool {
        precondition(model == LocalModel.parakeet.id)
        return await Transfer.shared.ready
    }
}

extension OnboardingParakeet {
    // Keep the original task handle so assertions run after even a late completion.
    var transferTask: Task<Void, Never> { task! }
}

@MainActor final class Setup {
    typealias NSWindow = NSObject
    let onboardingWindow: NSWindow? = NSWindow()
    let controller = AppController()
    let parakeet: OnboardingParakeet
    init(defaults: UserDefaults) { parakeet = OnboardingParakeet(defaults: defaults) }
    var onboardingParakeet: OnboardingParakeet { parakeet }
    var selected: String? = LocalModel.parakeet.id
    func choose(_ id: String) { selected = id }
    func appear(step: Int = 0) """ + appear + r"""
    func pick(_ engine: LocalModel) """ + pick + r"""
    func windowWillClose(_ notification: Notification) """ + close + r"""
    func close(_ window: NSWindow?) {
        windowWillClose(Notification(name: Notification.Name("test"), object: window))
    }
}
"""

tests = r"""
@main @MainActor struct Tests {
    static func main() async {
        let gate = Transfer.shared
        let suite = "ovf.test.welcome.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for test in ["resumed", "onboarded", "corrupt", "Intel", "missing helper",
                     "unsupported", "mixed", "low space", "saved model", "busy", "cached"] {
            machine = Machine()
            ParakeetStaging.attempts = 0
            let setup = Setup(defaults: defaults), app = setup.controller, owner = setup.parakeet
            switch test {
            case "resumed": app.settings.isNewInstall = false
            case "onboarded": app.settings.didOnboard = true
            case "corrupt": app.settings.settingsLoadFailed = true
            case "Intel": machine.silicon = false
            case "missing helper": machine.helper = false
            case "unsupported": app.settings.language = "hi"
            case "mixed": app.tools.mixed = true
            case "low space": machine.bytes -= 1
            case "saved model": app.settings.whisperModel = LocalModel.turbo.id
            case "busy": app.modelPreparation.preparing = true
            case "cached": ParakeetStaging.existing = true
            default: fatalError()
            }
            setup.appear()
            precondition(owner.state == .idle && !owner.active && gate.started == 0, test)
            precondition(ParakeetStaging.attempts == (test == "cached" ? 1 : 0), test)
        }

        machine = Machine()
        for test in ["switch", "close", "late switch", "ABA", "failed", "worker died",
                     "switch after ready", "destination appeared", "save failed", "success"] {
            let setup = Setup(defaults: defaults), app = setup.controller, owner = setup.parakeet
            ParakeetStaging.existing = false
            ParakeetStaging.attempts = 0
            ParakeetStaging.promotions = 0
            gate.started = 0
            gate.ready = true
            setup.appear(step: 1)
            precondition(!owner.active, "Only the welcome screen should start a transfer")
            setup.appear()
            let transfer = owner.transferTask
            precondition(owner.preparing && owner.state == .downloading(0), test)
            setup.appear()  // A repeated appearance must join the same work.
            while gate.held == nil || owner.state != .downloading(25) { await Task.yield() }
            precondition(ParakeetStaging.attempts == 1 && gate.started == 1, test)
            precondition(!owner.confirmed && app.adopted == nil, test)
            switch test {
            case "switch", "close":
                if test == "switch" {
                    setup.pick(.turbo)
                    precondition(setup.selected == LocalModel.turbo.id)
                } else {
                    setup.close(NSObject())
                    precondition(owner.preparing && !transfer.isCancelled)
                    setup.close(setup.onboardingWindow)
                }
                precondition(transfer.isCancelled && !owner.active, test)
            case "late switch": app.settings.whisperModel = LocalModel.turbo.id
            case "ABA": app.modelSelectionGeneration += 2
            case "worker died": gate.ready = false
            default: break
            }
            gate.finish(failing: test == "failed")
            await transfer.value
            precondition(!owner.preparing && app.adopted == nil, test)
            switch test {
            case "switch", "close", "late switch", "ABA":
                precondition(owner.state == .idle, test)
            case "failed", "worker died":
                precondition(owner.state == .failed, test)
            default:
                precondition(owner.state == .ready && owner.active, test)
                let premature = await owner.use(app)
                precondition(!premature && app.adopted == nil, test)
                owner.confirm()
                if test == "switch after ready" { setup.pick(.turbo) }
                if test == "destination appeared" { ParakeetStaging.existing = true }
                if test == "save failed" { app.canSave = false }
                let used = await owner.use(app)
                precondition(used == (test == "success"), test)
                precondition((app.adopted != nil) == used, test)
            }
            setup.appear()
            precondition(!owner.active && !owner.confirmed && gate.started == 1, test)
            precondition(ParakeetStaging.promotions == (test == "success" ? 1 : 0), test)
            precondition(ParakeetStaging.live == nil, "Staging still retained after " + test)
            // Simulate a relaunch before the first settings write.
            let reopened = Setup(defaults: UserDefaults(suiteName: suite)!)
            reopened.appear()
            precondition(!reopened.parakeet.active && ParakeetStaging.attempts == 1, test)
            defaults.removePersistentDomain(forName: suite)
        }
        print("PASS first-launch Parakeet eligibility, single transfer, cancellation and adoption")
    }
}
"""

with tempfile.TemporaryDirectory(prefix="ovf-early-parakeet-") as directory:
    root = Path(directory)
    harness = root / "EarlyParakeet.swift"
    harness.write_text("\n".join((owner, models, fixture, tests)))
    binary = root / "EarlyParakeet"
    subprocess.run(["swiftc", "-parse-as-library", "-module-cache-path", str(root / "modules"),
                    str(harness), "-o", str(binary)], check=True, timeout=90)
    subprocess.run([str(binary)], check=True, timeout=15)
