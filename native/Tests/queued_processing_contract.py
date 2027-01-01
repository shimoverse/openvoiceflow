#!/usr/bin/env python3
"""Production release/retry methods mark work before scheduling async processing."""
import importlib.util
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location(
    "completion", Path(__file__).with_name("dictation_completion_contract.py")
)
assert spec and spec.loader
h = importlib.util.module_from_spec(spec)
spec.loader.exec_module(h)
source = (root / "native/Sources/OpenVoiceFlow/AppController.swift").read_text()
methods = "\n".join(
    h.member(name, source=source)
    for name in ("private func stopAndProcess(", "private func retryLastTranscription()")
)
scratch = root / ".build/cloud-recheck-lifecycle"
scratch.mkdir(parents=True, exist_ok=True)
fixture = r"""
import Foundation
struct Destination { func validatedAtRelease() -> Self { self } }
struct Settings { var didOnboard = true; var autoPaste = true }
struct Mode {}
struct Style {}
struct Take {
    let id: UUID
    var destination: Destination
    let settings: Settings
    let mode: Mode
    let style: Style
    let context: String
    var pasteReturnDeadline: ContinuousClock.Instant?
}
final class Audio { func discard() {}; func stop() -> [Float] { [0.1] } }
enum HUDState { case tooShort, transcribing }
final class HUD {
    func hide() {}
    func show(_ state: HUDState) {}
}
enum DiagnosticStage { case capture }
enum UsageEvent { case dictationRetried }
enum DiagnosticReason { case microphoneUnavailable, noAudio, ok }
@MainActor final class AppController {
    func recordDiscovery(_ event: UsageEvent) {}
    func reportDiagnostic(_ stage: DiagnosticStage, _ reason: DiagnosticReason, duration: Double = 0) {}
    var isRecording = true
    var isWorking = false
    var maxRecordTask: Task<Void, Never>?
    var partialTask: Task<Void, Never>?
    var dictationTask: Task<Void, Never>?
    var lastSamples: [Float] = []
    var lastSpeechSeconds: Double = 0
    var pressTime = Date().addingTimeInterval(-1)
    var minSpeakSeconds: Double { 0.5 }
    var take: Take?
    var lastTake: Take?
    var lifecycle = DictationLifecycle()
    var dictationGeneration = 0
    var modelSelectionGeneration = 0
    var lastRecognizedText: String?
    struct LocalOnly {
        func cancel() {}
        func finish(sampleCount: Int) {}
    }
    let muse = LocalOnly()
    func cancelLiveDictation() { muse.cancel() }
    var privateMode = false
    var streamPartials = false
    struct ClockProbe { func start(seconds: Double) {} }
    let tools = ClockProbe()
    let audio = Audio()
    let hud = HUD()
    func recoverProduced() {}
    func process(_ samples: [Float], take: Take, generation: Int, selection: Int) async {}
    __METHODS__
    func release(at instant: ContinuousClock.Instant = .now) { stopAndProcess(releasedAt: instant) }
    func retry() { retryLastTranscription() }
}
@main struct Probe {
    @MainActor static func main() {
        let released = AppController()
        released.take = Take(id: released.lifecycle.begin(), destination: .init(),
                             settings: .init(), mode: .init(), style: .init(), context: "")
        let keyUp = ContinuousClock.now
        released.release(at: keyUp)
        precondition(released.isWorking && released.dictationTask != nil,
                     "release must mark processing before returning to the UI event loop")
        precondition(released.take?.pasteReturnDeadline == keyUp.advanced(by: .seconds(25)),
                     "automatic paste expires 25 seconds after key-up")
        let retry = AppController()
        retry.isRecording = false
        retry.lastSamples = [0.1]
        retry.lastTake = Take(id: retry.lifecycle.begin(), destination: .init(),
                              settings: .init(), mode: .init(), style: .init(), context: "",
                              pasteReturnDeadline: keyUp.advanced(by: .seconds(25)))
        retry.retry()
        precondition(retry.isWorking && retry.dictationTask != nil,
                     "retry must mark processing before returning to the UI event loop")
        precondition(retry.take?.pasteReturnDeadline == nil,
                     "retry must not open a new automatic return window")
        print("PASS: release and retry atomically mark processing before async transcription")
    }
}
""".replace("__METHODS__", methods)
(scratch / "Probe.swift").write_text(fixture)
subprocess.run(
    ["swiftc", "-parse-as-library", str(root / "native/Sources/OpenVoiceFlow/DictationLifecycle.swift"),
     str(scratch / "Probe.swift"), "-o", str(scratch / "probe")], check=True
)
raise SystemExit(subprocess.run([str(scratch / "probe")]).returncode)
