#!/usr/bin/env python3
"""Actual prepare/process/deliver + actual onboarding observer/fill transition.

ASR, AX delivery, stores and clipboard are in-memory boundaries. This is not
physical microphone or whole-window/device QA.
"""

# Embedded Swift fixtures preserve their source formatting; Python line length does not apply.
# ruff: noqa: E501

import importlib.util
import re
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location(
    "completion", Path(__file__).with_name("dictation_completion_contract.py")
)
assert spec and spec.loader
h = importlib.util.module_from_spec(spec)
spec.loader.exec_module(h)
scratch = root / ".build/release-blockers/onboarding"
scratch.mkdir(parents=True, exist_ok=True)
view_source = (root / "native/Sources/OpenVoiceFlow/OnboardingView.swift").read_text()
match = re.search(r"\.onChange\(of: controller\.(\w+)\) \{ text in", view_source)
assert match, "Actual final-text observer was not found; update harness"
signal = match.group(1)
closure = h.member(match.group(0), source=view_source)
closure_body = closure[closure.index("{") + 1 : closure.rindex("}")].split("text in", 1)[1]
view_members = "\n".join(
    h.member(s, source=view_source)
    for s in ("private var spokenText:", "private func completeFill()", "private func advanceToPayoff()")
)
controller_members = "\n".join(
    h.member(s, optional=s == "private func handleRewriteFailure(")
    for s in ("private func privateResult(", "private func prepareTake(", "private func process(", "private func recoverProduced()", "private func handleRewriteFailure(")
)
fixture = h.fixture.split("@main struct Probe {")[0]
fixture = fixture.replace("import Foundation", "import Foundation\nimport SwiftUI\nimport Combine", 1)
fixture = fixture.replace(
    "struct DictationDestination { let appName: String; let clipboardVersion: Int; var bundleID: String? = nil }",
    """struct DictationDestination {
    let appName:String
    let clipboardVersion:Int
    init(appName:String,clipboardVersion:Int=NSPasteboard.general.changeCount) {
        self.appName=appName; self.clipboardVersion=clipboardVersion
    }
    var bundleID:String? { appName == "Onboarding" ? "app.openvoiceflow" : "synthetic.browser" }
    func captureFocusedFieldAtStart()->Self { self }
}""",
)
fixture = fixture.replace(
    "struct FixtureSettings {",
    """enum Backend { case none, onDevice, openai; var needsAPIKey:Bool { self == .openai } }
enum FixtureStyle { case `default` }
enum RewriteMode { case humanProse; var label:String { "Human" } }
struct DictationCapture { let settings:FixtureSettings; let mode:RewriteMode; let style:FixtureStyle }
enum RewriteRouting { static func resolve(bundleID:String?,settings:FixtureSettings)->RewriteMode { .humanProse } }
struct FixtureSettings {
    var language="en"; var backend=Backend.none; var pausedCloudBackend:Backend?; var pausedCloudReason:String?; var cleanupModelOverride=""; var style=FixtureStyle.default
""",
)
fixture = fixture.replace(
    "enum HUDState { case result(tail:String), recovery(String) }",
    """enum HUDError { case timeout }
enum HUDState { case result(tail:String), recovery(String), tooShort, cleaning, error(HUDError) }""",
)
fixture = fixture.replace(
    "    var notices:[String]=[]", "    var notices:[String]=[]\n    func setModeLabel(_ text:String) {}"
)
fixture = fixture.replace(
    "    struct Take { let id:UUID; let settings:FixtureSettings; var pasteReturnDeadline:ContinuousClock.Instant? }",
    """    struct Take {
        let id:UUID; var destination=DictationDestination(appName:"Synthetic browser"); let settings:FixtureSettings
        var mode=RewriteMode.humanProse; var style=FixtureStyle.default; var context=""
        var pasteReturnDeadline:ContinuousClock.Instant?
    }
    final class LiveProbe {
        var message:String?
        var result:String?
        func hasActiveStream(for id:UUID) -> Bool { result != nil }
        func finalText(for id:UUID) async -> String? { result }
    }
    struct FullDecode {
        func finish(_ samples:[Float],decode:([Float]) async throws -> String) async throws -> String {
            try await decode(samples)
        }
    }
    var privateMode = false
    var routerConsent: UUID?
    struct Router {
        func transcribe(_ samples:[Float], captured:UUID?) async -> String? { "Router final." }
    }
    let router = Router()
    func speechLanguage(_ take:Take) -> String { take.settings.language }
    func preparedForDelivery(_ text:String,source:String,cloud:Bool,snippet:Bool=false) -> String { text }
    struct Metrics { func recognized() {} }
    let tools = Metrics()
    let localProgress=FullDecode()
    let muse=LiveProbe()
    let transcriber=FixtureTranscriber()
    var dictationGeneration=0; var modelSelectionGeneration=0; var modeSummary=""
    var cloudGate=FixtureCloudGate(); var rewriteIssue:FixtureIssue?; var onRecoveryIssue:((FixtureIssue)->Void)?
    var events:[String]=[]
    let profileStore=ContextStore(); let dictionaryStore=ContextStore(); let snippetStore=SnippetStore(); let log=FixtureLog()
    func snippetHints()->String { "" }
    __CONTROLLER_MEMBERS__
    func probeASR() async {
        prepareTake(destination:DictationDestination(appName:"Onboarding"),configuration:nil)
        await process([0],take:take!,generation:dictationGeneration,selection:modelSelectionGeneration)
    }
    func startOverlappingTake() {
        prepareTake(destination:DictationDestination(appName:"New take"),configuration:nil)
        isRecording=true
    }
    func completeOverlappingTake() async {
        guard let take else { return }
        isRecording=false
        await process([0],take:take,generation:dictationGeneration,selection:modelSelectionGeneration)
    }""",
)
fixture = fixture.replace(
    "var producedRaw:(id:UUID,text:String)?", "var producedRaw:(id:UUID,text:String,appName:String)?"
)
fixture = fixture.replace(
    "    var lastError:String?; var lastTranscript:String?; var partialTranscript:String?",
    """    var lastError:String?; var partialTranscript:String?
    @Published var lastTranscript:String?
    @Published var lastRecognizedText:String?""",
)
fixture = fixture.replace(
    "    var settings=FixtureSettings()",
    """    var settings=FixtureSettings() {
        didSet {
            if !preserveActiveTakeDuringCloudTransition &&
                (oldValue.backend != settings.backend || oldValue.cleanupModelOverride != settings.cleanupModelOverride) {
                invalidateDictation()
            }
        }
    }
    var preserveActiveTakeDuringCloudTransition=false
    var isRecording=false
    func invalidateDictation() { lifecycle.invalidate(); isRecording=false }""",
)
fixture = fixture.replace("__CONTROLLER_MEMBERS__", controller_members)
fixture = fixture.replace(
    "static var result=DeliveryStatus.copyAvailable",
    "static var result=DeliveryStatus.copyAvailable\n    static var delivered:[String]=[]\n    static var allowedWindowOnly = true",
).replace(
    "        onDelivery?()\n        if keepOnClipboard",
    "        allowedWindowOnly = allowWindowOnlyPaste\n        delivered.append(text)\n        onDelivery?()\n        if keepOnClipboard",
)
fixture += r"""
@MainActor final class FixtureTranscriber {
    var text="These are my recognized words."
    var onTranscribe:(()->Void)?
    func transcribe(_ samples:[Float],language:String) async throws ->String { onTranscribe?(); return text }
}
struct ContextStore { let promptFragment="" }
struct SnippetStore { func match(_ raw:String)->String? { nil } }
struct FixtureLog { func error(_ text:String) {} }
enum WhistleError:Error { case unsupportedLanguage }
enum RewriteFailure: String { case off, insufficientCredits, unavailable, suspiciousOutput, timeout, cancelled; var pausesCloud:Bool { self == .insufficientCredits } }
struct RewriteOutcome { let text:String; let reason:RewriteFailure? }
enum CleanupFactory { static func make(_ settings:FixtureSettings)->Int { 0 } }
enum RewriteEngine {
    static var nextFailure:RewriteFailure?
    static var calls=0
    static func run(_ raw:String,style:FixtureStyle,context:String,mode:RewriteMode,provider:Int) async ->RewriteOutcome {
        calls += 1
        if let reason=nextFailure { return .init(text:raw,reason:reason) }
        return .init(text:raw+" (rewritten)",reason:nil)
    }
}
struct FixtureIssue {
    let reason:RewriteFailure
    let paused:Bool
    init(reason:RewriteFailure) { self.reason=reason; self.paused=reason.pausesCloud }
    init(backend:Backend,reason:RewriteFailure,paused:Bool) { self.reason=reason; self.paused=paused }
    var title:String { reason == .insufficientCredits ? "API credits unavailable" : "Rewrite unavailable" }
}
typealias RewriteRecoveryIssue = FixtureIssue
struct FixtureCloudGate {
    var epoch=0
    mutating func failDuringRewrite(_ reason:RewriteFailure,backend:Backend,epoch:Int,settings:inout FixtureSettings)->FixtureIssue? {
        guard backend == .openai && epoch == self.epoch else { return nil }
        if reason == .insufficientCredits {
            settings.backend = .none; settings.pausedCloudBackend = backend
        }
        return FixtureIssue(reason:reason)
    }
}
enum DT { static var settle:Animation { .default } }
@MainActor final class OnboardingProbe {
    let controller:AppController
    var helloDone=false; var step=3; var revealedWords=0; var reduceMotion=true
    var fillTask:Task<Void,Never>?
    init(_ controller:AppController) { self.controller=controller }
    func onSignalChange(_ text:String?) { __CLOSURE_BODY__ }
    __VIEW_MEMBERS__
}
@main struct RecognitionProbe {
    @MainActor static func main() async {
        func require(_ ok:Bool,_ message:String) { if !ok { print("FAIL: \(message)"); exit(1) } }
        // SwiftUI onChange reads committed state, unlike a synchronous @Published
        // willSet sink. Flush the FIFO main-queue observer after the ASR call.
        func flushViewUpdates() async {
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        }
        for status in [DeliveryStatus.copyAvailable,.targetChanged] {
            let c=AppController(); c.settings.copyToClipboard=false; c.streamPartials=true; let view=OnboardingProbe(c)
            Paster.result=status
            Paster.delivered=[]
            let subscription=c.$__SIGNAL__.dropFirst().receive(on: DispatchQueue.main).sink { view.onSignalChange($0) }
            await c.probeASR(); await flushViewUpdates()
            require(Paster.delivered==[c.transcriber.text],"rewriting Off did not use the same production delivery path for raw text")
            require(view.step==4 && view.helloDone,"successful ASR with no editable onboarding field never advances actual Say-anything observer")
            require(c.lastTranscript==nil && c.settings.firstUseDate==nil && c.usageCounters.count==0 && c.analyticsClient.calls==0 && c.historyStore.rows.isEmpty,"recognition preview was counted as delivery")
            require(c.lifecycle.pending.isEmpty && c.lastRecognizedText==c.transcriber.text,"onboarding stays in the preview")
            view.step=3; view.helloDone=false
            await c.probeASR(); await flushViewUpdates()
            require(view.step==4 && view.helloDone,"repeated same text must still produce a new recognition signal")
            withExtendedLifetime(subscription) {}
        }
        let preview=AppController()
        preview.streamPartials=true
        Paster.result = .fieldUnverified
        await preview.probeASR()
        require(preview.hud.notices == ["Speech recognized"], "onboarding still needs speech feedback")
        require(preview.discovery == [.transcriptionCompleted] && !preview.diagnosticEvents.contains(.fieldUnverified),
                "the built-in speech preview has no paste field and must not generate a false paste error")
        let hidden=AppController()
        hidden.privateMode=true; hidden.settings.backend = .openai; hidden.settings.copyToClipboard=true
        hidden.muse.result="Never use cloud"; hidden.routerConsent=UUID()
        Paster.result = .pasteDispatched; Paster.delivered=[]
        let prior=NSPasteboard.general.text
        await hidden.probeASR()
        require(hidden.hud.hidden && hidden.hud.notices.isEmpty, "private paste must finish quietly")
        require(!Paster.allowedWindowOnly, "Private dictation must see a field before posting keyboard input")
        require(Paster.delivered==[hidden.transcriber.text] && hidden.historyStore.rows.isEmpty &&
                hidden.lifecycle.pending.isEmpty && hidden.usageCounters.count==0 && hidden.analyticsClient.calls==0 &&
                hidden.lastRecognizedText==nil && hidden.lastTranscript==nil && NSPasteboard.general.text==prior,
                "Private dictation must use local speech without cleanup, retention, sync or replay")
        Paster.result = .pasteUnconfirmed
        hidden.hud.hidden=false
        await hidden.probeASR()
        require(hidden.discovery.isEmpty && hidden.diagnosticEvents.isEmpty, "private takes must not record paste or recognition events")
        require(hidden.hud.hidden && hidden.hud.notices.isEmpty &&
                hidden.historyStore.rows.isEmpty && hidden.lifecycle.pending.isEmpty &&
                hidden.usageCounters.count==0 && hidden.pasteLastID==nil && NSPasteboard.general.text==prior,
                "an unread private paste must never suggest History or retain a replay")
        for outcome in [DeliveryStatus.pasteUnconfirmed, .targetChanged, .fieldUnverified, .unsafeField, .accessibilityMissing, .copyAvailable] {
            let blocked=AppController()
            blocked.privateMode=true
            Paster.result=outcome
            await blocked.probeASR()
            require(blocked.hud.hidden && blocked.hud.notices.isEmpty &&
                    blocked.historyStore.rows.isEmpty && blocked.lifecycle.pending.isEmpty,
                    "private dictation must always finish silently without retaining text")
        }
        Paster.result = .pasteDispatched
        let directPrivate=AppController()
        directPrivate.privateMode=true
        await directPrivate.probeASR()
        require(directPrivate.hud.hidden && directPrivate.hud.notices.isEmpty, "private direct insertion must finish quietly")
        let routed=AppController()
        routed.routerConsent=UUID(); Paster.delivered=[]
        routed.transcriber.onTranscribe={fatalError("Router success ran local ASR")}
        await routed.probeASR()
        require(routed.discovery == [.transcriptionCompleted, .pasteDispatched], "count recognition separately from dispatch")
        require(Paster.delivered==["Router final."] && routed.historyStore.rows==["Router final."],"Router final delivered once")
        let live=AppController()
        live.muse.result="Live final."
        live.transcriber.onTranscribe={fatalError("Live final caused a second local transcription")}
        Paster.result = .pasteDispatched; Paster.delivered=[]
        await live.probeASR()
        require(Paster.delivered==["Live final."] && live.historyStore.rows==["Live final."],
                "Meta must deliver one final result and record it once")
        let localRecovery=AppController()
        localRecovery.muse.message="Offline"
        Paster.delivered=[]
        await localRecovery.probeASR()
        require(Paster.delivered==[localRecovery.transcriber.text] && localRecovery.historyStore.rows==[localRecovery.transcriber.text],
                "Meta failure must run local transcription and deliver once")
        let rewritten=AppController(); rewritten.settings.copyToClipboard=false; rewritten.settings.backend = .onDevice
        Paster.result = .targetChanged; Paster.delivered=[]
        await rewritten.probeASR()
        let expected=rewritten.transcriber.text+" (rewritten)"
        require(Paster.delivered==[expected] && rewritten.lifecycle.pending.first?.text==expected,
            "rewriting On did not use the same delivery path and preserve Copy fallback")
        let copied=AppController(); copied.settings.selectClipboardCopy(true); Paster.result = .fieldUnverified; Paster.delivered=[]
        _=NSPasteboard.general.clearContents(); _=NSPasteboard.general.setString("prior copy",forType:.string)
        await copied.probeASR()
        require(copied.discovery == [.transcriptionCompleted] && copied.diagnosticEvents.contains(.fieldUnverified),
                "a copy after a blocked paste must not count as a paste command")
        require(Paster.delivered==[copied.transcriber.text] && NSPasteboard.general.text==copied.transcriber.text &&
                copied.lastRecognizedText==copied.transcriber.text && copied.lastTranscript==copied.transcriber.text &&
                copied.lifecycle.pending.first?.completed == true && copied.historyStore.rows==[copied.transcriber.text],
                "opted-in clipboard must receive final raw ASR text even when automatic paste cannot run")
        let stale=AppController(); let staleView=OnboardingProbe(stale)
        let staleSubscription=stale.$__SIGNAL__.dropFirst().receive(on: DispatchQueue.main).sink { staleView.onSignalChange($0) }
        stale.transcriber.onTranscribe={ stale.lifecycle.invalidate() }
        await stale.probeASR(); await flushViewUpdates()
        require(staleView.step==3 && stale.lastRecognizedText==nil,"superseded ASR advanced onboarding")
        for empty in ["", "   \n"] {
            let c=AppController(); let view=OnboardingProbe(c)
            c.transcriber.text=empty
            let subscription=c.$__SIGNAL__.dropFirst().receive(on: DispatchQueue.main).sink { view.onSignalChange($0) }
            await c.probeASR(); await flushViewUpdates()
            require(c.discovery.isEmpty,"an empty transcription must not count as a speech result")
            require(view.step==3 && !view.helloDone && c.lastRecognizedText==nil,"empty recognition advanced onboarding")
            withExtendedLifetime(subscription) {}
        }
        let billing=AppController(); billing.settings.backend = .openai
        Paster.result = .pasteDispatched
        RewriteEngine.nextFailure = .insufficientCredits
        Paster.onDelivery = { billing.events.append("delivery") }
        billing.onRecoveryIssue = { _ in billing.events.append("recovery") }
        await billing.probeASR()
        require(billing.lifecycle.pending.first?.completed == true &&
                billing.historyStore.rows == [billing.transcriber.text],
                "raw fallback must finish delivery before pausing a failed provider")
        require(billing.lifecycle.pending.first?.notice.contains("credits unavailable") == true &&
                billing.lifecycle.pending.first?.notice.contains("raw transcript") == true,
                "recovery notice must identify the actual provider problem rather than only saying rewrite unavailable")
        require(billing.settings.backend == .none && billing.settings.pausedCloudBackend == .openai &&
                billing.rewriteIssue?.reason == .insufficientCredits && billing.events == ["delivery", "recovery"],
                "provider billing failure must switch cleanup off and present recovery AFTER raw delivery")
        let overlap=AppController(); overlap.settings.backend = .openai
        Paster.result = .pasteDispatched
        RewriteEngine.nextFailure = .insufficientCredits
        var newerID:UUID?
        Paster.onDelivery = {
            overlap.events.append("delivery")
            overlap.startOverlappingTake()
            newerID=overlap.take?.id
        }
        overlap.onRecoveryIssue = { _ in overlap.events.append("recovery") }
        await overlap.probeASR()
        require(overlap.settings.backend == .none && overlap.settings.pausedCloudBackend == .openai &&
                overlap.events == ["delivery", "recovery"] && overlap.lifecycle.pending.first?.completed == true &&
                overlap.lifecycle.current == newerID && overlap.isRecording,
                "a new take during the paste wait must not lose an already-confirmed persistent provider failure")
        overlap.isRecording=false; Paster.onDelivery=nil
        let cloudCalls=RewriteEngine.calls
        await overlap.completeOverlappingTake()
        require(RewriteEngine.calls == cloudCalls && overlap.lifecycle.pending.first?.text == overlap.transcriber.text,
                "new take captured before cloud pause must use raw speech, not retry the failed provider")
        let fallback=AppController(); fallback.settings.backend = .openai; fallback.settings.copyToClipboard=false
        RewriteEngine.nextFailure = .suspiciousOutput
        Paster.onDelivery = { fallback.events.append("delivery") }
        fallback.onRecoveryIssue = { _ in fallback.events.append("recovery") }
        await fallback.probeASR()
        await fallback.probeASR()
        require(fallback.settings.backend == .openai && fallback.rewriteIssue == nil &&
                fallback.events == ["delivery", "delivery"] &&
                fallback.historyStore.rows == [fallback.transcriber.text, fallback.transcriber.text] &&
                fallback.lifecycle.pending.allSatisfy({ $0.completed && $0.text == fallback.transcriber.text }),
                "two rejected rewrites must deliver original words without repeated recovery panels or disabling cleanup")
        RewriteEngine.nextFailure = .timeout
        await fallback.probeASR()
        require(fallback.events == ["delivery", "delivery", "delivery"] && fallback.rewriteIssue == nil &&
                fallback.settings.backend == .openai,
                "a one-take timeout must retain raw delivery without an automatic recovery panel")
        let localFallback=AppController(); localFallback.settings.backend = .onDevice
        RewriteEngine.nextFailure = .suspiciousOutput
        Paster.onDelivery = { localFallback.events.append("delivery") }
        localFallback.onRecoveryIssue = { _ in localFallback.events.append("recovery") }
        await localFallback.probeASR()
        require(localFallback.events == ["delivery"] && localFallback.rewriteIssue == nil &&
                localFallback.settings.backend == .onDevice && localFallback.lifecycle.pending.first?.completed == true,
                "a rejected on-device rewrite must keep raw delivery and not open a recovery panel")
        let local=AppController(); local.settings.backend = .onDevice
        RewriteEngine.nextFailure = .unavailable
        Paster.onDelivery = { local.events.append("delivery") }
        local.onRecoveryIssue = { _ in local.events.append("recovery") }
        await local.probeASR()
        require(local.lifecycle.pending.first?.completed == true && local.settings.backend == .none &&
                local.rewriteIssue?.reason == .unavailable && local.events == ["delivery", "recovery"],
                "a genuinely unavailable on-device model must pause cleanup after retaining the raw take")
        Paster.onDelivery = nil; RewriteEngine.nextFailure = nil
        withExtendedLifetime(staleSubscription) {}
        print("PASS: actual ASR/controller uses shared delivery for rewrite Off/On; onboarding advances without paste or false completion; repeated, stale and empty recognition guarded")
    }
}
"""
fixture = (
    fixture.replace("__CLOSURE_BODY__", closure_body)
    .replace("__VIEW_MEMBERS__", view_members)
    .replace("__SIGNAL__", signal)
)
(scratch / "Probe.swift").write_text(fixture)
subprocess.run(
    [
        "swiftc",
        str(root / "native/Sources/OpenVoiceFlow/DictationLifecycle.swift"),
        str(root / "native/Sources/OpenVoiceFlow/HUDPresentationPolicy.swift"),
        str(scratch / "Probe.swift"),
        "-o",
        str(scratch / "probe"),
    ],
    check=True,
)
raise SystemExit(subprocess.run([str(scratch / "probe")]).returncode)
