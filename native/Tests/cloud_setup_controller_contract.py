#!/usr/bin/env python3
"""Run the production provider-selection method against isolated state."""
# Embedded Swift fixture keeps native formatting; Python E501 excludes only fixture lines.
# ruff: noqa: E501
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
scratch = root / ".build/provider-recovery/controller"
scratch.mkdir(parents=True, exist_ok=True)
source = (root / "native/Sources/OpenVoiceFlow/AppController.swift").read_text()
choose = h.member("func chooseBackend(_ backend:", source=source)
run_validation = h.member("private func runCloudValidation(", source=source)
begin_key_edit = h.member("func beginCloudKeyEdit(", optional=True, source=source)
provide_key = h.member("func provideCloudKey(", optional=True, source=source)
provide_model = h.member("func provideCloudModel(", optional=True, source=source)
present_paused = h.member("func presentPausedCloudRecovery(", optional=True, source=source)
fixture = r"""
import Foundation

enum Backend { case none, openai, onDevice; var needsAPIKey: Bool { self == .openai } }
struct Settings {
    var backend: Backend = .none
    var pausedCloudBackend: Backend?
    var pausedCloudReason: String?
    var cleanupModelOverride = ""
    var saveSucceeds = true
    mutating func selectRewriteBackend(_ selected: Backend, available: Bool) -> Bool {
        backend = selected; return true
    }
    @discardableResult func save() -> Bool { saveSucceeds }
}
enum NativeRewrite { static let available = true }
@MainActor final class AppController {
    var settings = Settings() {
        didSet {
            if !preserveActiveTakeDuringCloudTransition &&
                (oldValue.backend != settings.backend ||
                 oldValue.cleanupModelOverride != settings.cleanupModelOverride) {
                invalidateDictation()
            }
        }
    }
    var preserveActiveTakeDuringCloudTransition = false
    var isRecording = false
    var isWorking = false
    var invalidations = 0
    func invalidateDictation() { invalidations += 1; isRecording = false; isWorking = false }
    var lastError: String?
    var cloudStatusMessage: String?
    var cloudChecking = false
    var cloudGate = FakeGate()
    var validationTask: Task<Void, Never>?
    var rewriteIssue: FakeIssue?
    var onRecoveryIssue: ((FakeIssue) -> Void)?
    var onRecoveryResolved: (() -> Void)?
    var keyRead: (Backend) -> String? = { _ in nil }
    var keyWrite: (String, Backend) -> Bool = { _, _ in true }
    var validateCloudProvider: (Backend, String, String) async -> FakeReason? = { _, _, _ in nil }
    __RUN_VALIDATION__
    __CHOOSE__
    __BEGIN_KEY_EDIT__
    __PROVIDE_KEY__
    __PROVIDE_MODEL__
    __PRESENT_PAUSED__
}
struct FakeGate {
    var epoch = 0
    mutating func begin(_ backend: Backend, settings: inout Settings) -> Int {
        epoch += 1
        if backend.needsAPIKey { settings.backend = .none; settings.pausedCloudBackend = backend }
        else { settings.backend = backend; settings.pausedCloudBackend = nil }
        settings.pausedCloudReason = nil
        return epoch
    }
    mutating func finish(_ backend: Backend, epoch request: Int, failure: FakeReason?,
                         keyStored: Bool, previouslyValidated: Bool = false,
                         settings: inout Settings) -> FakeIssue? {
        guard request == epoch && settings.pausedCloudBackend == backend else { return nil }
        if let reason = failure ?? (keyStored ? nil : .storageUnavailable) {
            if previouslyValidated && keyStored && reason == .timeout {
                settings.backend = backend; settings.pausedCloudBackend = nil
                return FakeIssue(reason: reason, paused: false)
            }
            settings.pausedCloudReason = reason.rawValue
            return FakeIssue(reason: reason)
        }
        settings.backend = backend; settings.pausedCloudBackend = nil; settings.pausedCloudReason = nil
        return nil
    }
}
enum FakeReason: String { case missingKey, invalidKey, invalidModel, storageUnavailable, timeout }
typealias RewriteFailure = FakeReason
struct FakeIssue {
    let reason: FakeReason
    let paused: Bool
    init(reason: FakeReason, paused: Bool = true) { self.reason = reason; self.paused = paused }
    init(backend: Backend, reason: FakeReason, paused: Bool) { self.reason = reason; self.paused = paused }
    var title: String { reason == .invalidKey ? "API key rejected" : "API key unavailable" }
}
typealias RewriteRecoveryIssue = FakeIssue
@main struct Probe {
    @MainActor static func main() async {
        let controller = AppController()
        var initialNotices = 0
        controller.onRecoveryIssue = { _ in initialNotices += 1 }
        controller.chooseBackend(.openai)
        guard controller.settings.backend == .none && controller.settings.pausedCloudBackend == .openai else {
            print("FAIL: choosing a cloud provider with no key enabled unvalidated AI cleanup")
            exit(1)
        }
        guard controller.cloudStatusMessage?.contains("API key") == true else {
            print("FAIL: missing key selection gave no next step")
            exit(1)
        }
        guard controller.rewriteIssue?.reason == .missingKey && initialNotices == 1 else {
            print("FAIL: selecting a cloud provider with no key did not present actionable setup")
            exit(1)
        }
        let existing = AppController()
        existing.keyRead = { _ in "synthetic-test-only" }
        existing.validateCloudProvider = { _, key, _ in
            guard key == "synthetic-test-only" else { return .invalidKey }
            return nil
        }
        existing.chooseBackend(.openai)
        for _ in 0..<30 where existing.cloudChecking {
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard existing.settings.backend == .openai && existing.settings.pausedCloudBackend == nil &&
              existing.cloudStatusMessage?.contains("accepted") == true else {
            print("FAIL: a previously stored key was enabled without or never after the bounded model/key test")
            exit(1)
        }
        existing.validateCloudProvider = { _, _, _ in .timeout }
        existing.chooseBackend(.openai)
        for _ in 0..<30 where existing.cloudChecking { try? await Task.sleep(for: .milliseconds(20)) }
        guard existing.settings.backend == .openai && existing.settings.pausedCloudBackend == nil &&
              existing.rewriteIssue?.reason == .timeout else {
            print("FAIL: a temporary recheck timeout disabled the previously working key")
            exit(1)
        }
        existing.provideCloudKey("synthetic-test-only", for: .openai)
        for _ in 0..<30 where existing.cloudChecking { try? await Task.sleep(for: .milliseconds(20)) }
        guard existing.settings.backend == .openai && existing.settings.pausedCloudBackend == nil &&
              existing.rewriteIssue?.paused == false else {
            print("FAIL: Dashboard recheck of unchanged key disabled cleanup after a temporary timeout")
            exit(1)
        }
        existing.settings.cleanupModelOverride = "working-model"
        existing.validateCloudProvider = { _, _, model in model == "invalid" ? .invalidModel : .timeout }
        existing.provideCloudModel("invalid", for: .openai)
        for _ in 0..<30 where existing.cloudChecking { try? await Task.sleep(for: .milliseconds(20)) }
        guard existing.settings.backend == .openai && existing.settings.cleanupModelOverride == "working-model" &&
              existing.cloudStatusMessage?.contains("model") == true else {
            print("FAIL: rejected model candidate disabled or replaced the working backend/model")
            exit(1)
        }
        existing.provideCloudModel("temporary", for: .openai)
        for _ in 0..<30 where existing.cloudChecking { try? await Task.sleep(for: .milliseconds(20)) }
        guard existing.settings.backend == .openai && existing.settings.cleanupModelOverride == "working-model" else {
            print("FAIL: transient model validation disabled working cleanup")
            exit(1)
        }
        existing.validateCloudProvider = { _, _, model in model == "replacement" ? nil : .invalidModel }
        existing.provideCloudModel("replacement", for: .openai)
        for _ in 0..<30 where existing.cloudChecking { try? await Task.sleep(for: .milliseconds(20)) }
        guard existing.settings.backend == .openai && existing.settings.cleanupModelOverride == "replacement" else {
            print("FAIL: validated model replacement did not commit")
            exit(1)
        }
        existing.settings.saveSucceeds=false
        existing.validateCloudProvider = { _, _, _ in nil }
        existing.provideCloudModel("unsaved-model", for: .openai)
        for _ in 0..<30 where existing.cloudChecking { try? await Task.sleep(for: .milliseconds(20)) }
        guard existing.settings.backend == .openai && existing.settings.cleanupModelOverride == "replacement" else {
            print("FAIL: failed model persistence replaced the working model in memory")
            exit(1)
        }
        existing.settings.saveSucceeds=true
        let modelStale=AppController()
        modelStale.settings.backend = .openai
        modelStale.settings.cleanupModelOverride = "replacement"
        modelStale.keyRead = { _ in "synthetic-test-only" }
        var modelHeld: CheckedContinuation<FakeReason?, Never>?
        modelStale.validateCloudProvider = { _, _, _ in await withCheckedContinuation { modelHeld = $0 } }
        modelStale.provideCloudModel("too-late", for: .openai)
        for _ in 0..<30 where modelHeld == nil { try? await Task.sleep(for: .milliseconds(20)) }
        guard let modelHeld else { print("FAIL: model validation did not start"); exit(1) }
        modelStale.chooseBackend(.none)
        modelHeld.resume(returning: nil)
        try? await Task.sleep(for: .milliseconds(30))
        guard modelStale.settings.backend == .none && modelStale.settings.cleanupModelOverride == "replacement" else {
            print("FAIL: late model check reactivated cleanup after explicit Off")
            exit(1)
        }
        let modelEdit=AppController()
        modelEdit.settings.backend = .openai
        modelEdit.keyRead = { _ in "synthetic-test-only" }
        var editHeld: CheckedContinuation<FakeReason?, Never>?
        modelEdit.validateCloudProvider = { _, _, _ in await withCheckedContinuation { editHeld = $0 } }
        modelEdit.provideCloudModel("candidate", for: .openai)
        for _ in 0..<30 where editHeld == nil { try? await Task.sleep(for: .milliseconds(20)) }
        guard let editHeld else { print("FAIL: model check did not start before key edit"); exit(1) }
        modelEdit.beginCloudKeyEdit(for: .openai)
        guard modelEdit.settings.backend == .openai && !modelEdit.cloudChecking else {
            print("FAIL: editing the key left a cancelled model check stuck in progress")
            exit(1)
        }
        editHeld.resume(returning: nil)
        existing.beginCloudKeyEdit(for: .openai)
        guard existing.settings.backend == .openai && existing.settings.pausedCloudBackend == nil else {
            print("FAIL: editing and reverting an uncommitted key stranded the validated provider off")
            exit(1)
        }
        existing.isRecording = true
        let priorInvalidations = existing.invalidations
        existing.chooseBackend(.openai)
        guard existing.isRecording && existing.settings.backend == .openai &&
              existing.invalidations == priorInvalidations && !existing.cloudChecking else {
            print("FAIL: rechecking the already-active provider discarded a live recording")
            exit(1)
        }
        existing.provideCloudKey("synthetic-test-only", for: .openai)
        guard existing.isRecording && existing.settings.backend == .openai &&
              existing.invalidations == priorInvalidations && !existing.cloudChecking else {
            print("FAIL: submitting an unchanged key discarded a live recording")
            exit(1)
        }
        existing.isRecording = false; existing.isWorking = true
        existing.chooseBackend(.openai)
        guard existing.isWorking && existing.invalidations == priorInvalidations else {
            print("FAIL: rechecking the active provider cancelled in-progress transcription or delivery")
            exit(1)
        }
        let pendingActivation = AppController()
        var heldActivation: CheckedContinuation<FakeReason?, Never>?
        pendingActivation.keyRead = { _ in "synthetic-test-only" }
        pendingActivation.validateCloudProvider = { _, _, _ in
            await withCheckedContinuation { heldActivation = $0 }
        }
        pendingActivation.chooseBackend(.openai)
        for _ in 0..<30 where heldActivation == nil { try? await Task.sleep(for: .milliseconds(20)) }
        guard let heldActivation else { print("FAIL: provider check did not start"); exit(1) }
        pendingActivation.isRecording = true // Raw take began while the model check was pending.
        let beforeActivation = pendingActivation.invalidations
        heldActivation.resume(returning: nil)
        for _ in 0..<30 where pendingActivation.cloudChecking { try? await Task.sleep(for: .milliseconds(20)) }
        guard pendingActivation.settings.backend == .openai && pendingActivation.isRecording &&
              pendingActivation.invalidations == beforeActivation else {
            print("FAIL: model-check completion discarded a raw take recorded during validation")
            exit(1)
        }
        let entry = AppController()
        var stored: String?
        var calls = 0
        entry.keyRead = { _ in stored }
        entry.keyWrite = { value, _ in stored = value; return true }
        entry.validateCloudProvider = { _, value, _ in
            calls += 1
            return value == "synthetic-new" ? nil : .invalidKey
        }
        entry.chooseBackend(.openai)
        entry.beginCloudKeyEdit(for: .openai)
        entry.provideCloudKey("synthetic-new", for: .openai)
        for _ in 0..<30 where entry.cloudChecking { try? await Task.sleep(for: .milliseconds(20)) }
        guard entry.settings.backend == .openai && entry.settings.pausedCloudBackend == nil &&
              stored == "synthetic-new" && calls == 1 else {
            print("FAIL: a new key was not checked once before storing and enabling cleanup")
            exit(1)
        }
        let modelSetup=AppController()
        modelSetup.settings.cleanupModelOverride="original-model"
        modelSetup.keyRead = { _ in "synthetic-existing" }
        modelSetup.validateCloudProvider = { _, _, model in model == "bad-model" ? .invalidModel : nil }
        modelSetup.chooseBackend(.openai, modelOverride: "bad-model")
        for _ in 0..<30 where modelSetup.cloudChecking { try? await Task.sleep(for: .milliseconds(20)) }
        guard modelSetup.settings.backend == .none && modelSetup.settings.cleanupModelOverride == "original-model" else {
            print("FAIL: invalid setup model replaced committed model before validation"); exit(1)
        }
        modelSetup.chooseBackend(.openai, modelOverride: "accepted-model")
        for _ in 0..<30 where modelSetup.cloudChecking { try? await Task.sleep(for: .milliseconds(20)) }
        guard modelSetup.settings.backend == .openai && modelSetup.settings.cleanupModelOverride == "accepted-model" else {
            print("FAIL: validated setup model did not persist with provider selection"); exit(1)
        }
        let rejected = AppController()
        var rejectedWrites = 0
        rejected.keyWrite = { _, _ in rejectedWrites += 1; return true }
        rejected.validateCloudProvider = { _, _, _ in .invalidKey }
        rejected.chooseBackend(.openai)
        rejected.beginCloudKeyEdit(for: .openai)
        rejected.provideCloudKey("synthetic-bad", for: .openai)
        for _ in 0..<30 where rejected.cloudChecking { try? await Task.sleep(for: .milliseconds(20)) }
        guard rejected.settings.backend == .none && rejected.settings.pausedCloudBackend == .openai &&
              rejected.rewriteIssue?.reason == .invalidKey && rejectedWrites == 0 else {
            print("FAIL: an invalid new key overwrote the saved key or enabled cleanup")
            exit(1)
        }
        let removal = AppController()
        var savedKey: String? = "synthetic-old"
        var checks = 0
        removal.keyRead = { _ in savedKey }
        removal.keyWrite = { value, _ in savedKey = value.isEmpty ? nil : value; return true }
        removal.validateCloudProvider = { _, _, _ in checks += 1; return nil }
        removal.chooseBackend(.openai)
        for _ in 0..<30 where removal.cloudChecking { try? await Task.sleep(for: .milliseconds(20)) }
        removal.beginCloudKeyEdit(for: .openai)
        removal.provideCloudKey("", for: .openai)
        guard savedKey == nil && removal.settings.backend == .none &&
              removal.rewriteIssue?.reason == .missingKey && checks == 1 else {
            print("FAIL: clearing a saved key did not remove it or made a paid validation request")
            exit(1)
        }
        let stale = AppController()
        var pending: CheckedContinuation<FakeReason?, Never>?
        var staleWrites = 0
        stale.keyRead = { _ in "synthetic-old" }
        stale.keyWrite = { _, _ in staleWrites += 1; return true }
        stale.validateCloudProvider = { _, _, _ in
            await withCheckedContinuation { continuation in pending = continuation }
        }
        stale.chooseBackend(.openai)
        for _ in 0..<30 where pending == nil { try? await Task.sleep(for: .milliseconds(20)) }
        guard let pending else { print("FAIL: old provider probe never started"); exit(1) }
        stale.chooseBackend(.none)
        pending.resume(returning: .invalidKey)
        try? await Task.sleep(for: .milliseconds(30))
        guard stale.settings.backend == .none && stale.settings.pausedCloudBackend == nil &&
              stale.rewriteIssue == nil && staleWrites == 0 else {
            print("FAIL: a stale validation result overrode a newer Off choice")
            exit(1)
        }
        let reopened = AppController()
        reopened.settings.pausedCloudBackend = .openai
        reopened.settings.pausedCloudReason = FakeReason.invalidKey.rawValue
        var presented = 0
        reopened.onRecoveryIssue = { _ in presented += 1 }
        reopened.presentPausedCloudRecovery()
        guard reopened.rewriteIssue?.reason == .invalidKey && presented == 1 else {
            print("FAIL: after restart/dismissal a paused provider has no way to reopen the cause and key fix")
            exit(1)
        }
        print("PASS: missing key stays raw; existing/new keys validate before activation; "
              + "rejected keys never save")
    }
}
"""
fixture = (
    fixture.replace("__CHOOSE__", choose)
    .replace("__RUN_VALIDATION__", run_validation)
    .replace("__BEGIN_KEY_EDIT__", begin_key_edit)
    .replace("__PROVIDE_KEY__", provide_key)
    .replace("__PROVIDE_MODEL__", provide_model)
    .replace("__PRESENT_PAUSED__", present_paused)
)
(scratch / "Probe.swift").write_text(fixture)
subprocess.run(["swiftc", "-parse-as-library", str(scratch / "Probe.swift"), "-o", str(scratch / "probe")], check=True)
raise SystemExit(subprocess.run([str(scratch / "probe")]).returncode)
