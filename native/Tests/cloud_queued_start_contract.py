#!/usr/bin/env python3
"""Exercise the production startRecording guard with a queued hotkey snapshot."""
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
method = h.member("private func startRecording(")
scratch = root / ".build/cloud-queued-start"
scratch.mkdir(parents=True, exist_ok=True)
fixture = r"""
import Foundation
struct FixtureSettings {
    var backend = Backend.none
    var cleanupModelOverride = "old-model"
    var whisperModel = "base"
    var hotkey = FixtureHotkey.fn
    var liveTranscript = false
}
enum Backend { case none, openai }
enum FixtureHotkey { case fn }
struct DictationCapture { let settings: FixtureSettings }
struct DictationDestination {}
struct MeetingStore {
    var isRecording = false
    var isTranscribing = false
    var isFinalizing = false
}
final class FixtureAudio {
    var starts = 0
    func start() throws { starts += 1 }
}
enum HUDError { case microphone }
enum HUDState { case recording(hotkey: FixtureHotkey), error(HUDError) }
struct FixtureHUD {
    func setMaxSeconds(_ seconds: Double) {}
    func setShowChip(_ show: Bool) {}
    func show(_ state: HUDState) {}
}
struct FixtureLog { func error(_ message: String) {} }
enum DiagnosticStage { case capture }
enum DiagnosticReason { case microphoneUnavailable, noAudio, ok }
enum FixtureUsageEvent { case dictationStarted }
@MainActor final class AppController {
    func recordDiscovery(_ event: FixtureUsageEvent) {}
    func reportDiagnostic(_ stage: DiagnosticStage, _ reason: DiagnosticReason, duration: Double = 0) {}
    var settings = FixtureSettings()
    var isListening = true
    var isRecording = false
    var pausedUntil: Date?
    var meetingOperation = false
    var meetingStore = MeetingStore()
    var dictationTask: Task<Void, Never>?
    var dictationGeneration = 0
    var isWorking = false
    var pressTime = Date.distantPast
    var maxRecordingSeconds: Double { 30 }
    var shouldShowHotkeyChip = false
    var streamPartials = false
    var maxRecordTask: Task<Void, Never>?
    var lastError: String?
    var audio = FixtureAudio()
    var hud = FixtureHUD()
    var log = FixtureLog()
    var prepareCalls = 0
    func prepareTake(destination: DictationDestination, configuration: DictationCapture?) { prepareCalls += 1 }
    func captureReturnField() { precondition(audio.starts == 1 && isRecording) }
    func canBegin(_ capture: DictationCapture?) -> Bool { true }
    func cancelLiveDictation() {}
    func startLiveDictation(_ configuration: DictationCapture?) -> Bool { false }
    func startPartialStream() {}
    func stopAndProcess() {}
    __METHOD__
    func press(_ configuration: DictationCapture?) {
        startRecording(destination: .init(), configuration: configuration)
    }
}
@main struct Probe {
    @MainActor static func main() {
        let staleOff = AppController()
        staleOff.settings.backend = .none
        var old = FixtureSettings(); old.backend = .openai
        staleOff.press(.init(settings: old))
        precondition(staleOff.prepareCalls == 0 && staleOff.audio.starts == 0,
                     "queued press captured before Off must not start a cloud take")
        let staleModel = AppController()
        staleModel.settings.backend = .openai
        staleModel.settings.cleanupModelOverride = "new-model"
        staleModel.press(.init(settings: old))
        precondition(staleModel.prepareCalls == 0 && staleModel.audio.starts == 0,
                     "queued press must not use a superseded cleanup model")
        let stopped = AppController()
        stopped.isListening = false
        stopped.press(.init(settings: stopped.settings))
        precondition(stopped.prepareCalls == 0 && stopped.audio.starts == 0,
                     "a queued press must not restart recording after listening was stopped")
        let current = AppController()
        current.press(.init(settings: current.settings))
        precondition(current.prepareCalls == 1 && current.audio.starts == 1 && current.isRecording,
                     "matching event-time configuration must still begin normal dictation")
        print("PASS: stale queued press cannot reopen cloud after Off/model change or stop; matching take starts")
    }
}
""".replace("__METHOD__", method)
(scratch / "Probe.swift").write_text(fixture)
subprocess.run(["swiftc", "-parse-as-library", str(scratch / "Probe.swift"), "-o", str(scratch / "probe")], check=True)
raise SystemExit(subprocess.run([str(scratch / "probe")]).returncode)
