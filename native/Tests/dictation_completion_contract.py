#!/usr/bin/env python3
"""Execute exact production completion/Copy methods with in-memory I/O boundaries."""

# Embedded Swift fixtures preserve their source formatting; Python line length does not apply.
# ruff: noqa: E501

import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[2]
scratch = root / ".build/release-blockers/completion"
scratch.mkdir(parents=True, exist_ok=True)
source = (root / "native/Sources/OpenVoiceFlow/AppController.swift").read_text()


def member(signature, optional=False, source=source):
    if signature not in source and optional:
        return ""
    start = source.index(signature)
    opening = source.index("{", start)
    depth = 0
    for end in range(opening, len(source)):
        if source[end] == "{":
            depth += 1
        elif source[end] == "}":
            depth -= 1
            if depth == 0:
                return source[start : end + 1]
    raise AssertionError(signature)


methods = "\n".join(
    member(s, optional)
    for s, optional in [
        ("private func deliver(", False),
        ("private func recordPasteOutcome(", False),
        ("private func pasteDiagnostic(", False),
        ("func copyPending(", False),
        ("func dismissPending(", False),
        ("private func cancelPendingAutomaticPaste(", False),
        ("func historyCopied(", False),
        ("private func markFirstSuccess()", False),
        ("private func completePending(", True),
    ]
)
paster = (root / "native/Sources/OpenVoiceFlow/Paster.swift").read_text()
copy_method = member("static func copy(", source=paster)
copy_protocols = paster[
    paster.index("struct PasteboardWriteResult") : paster.index("@MainActor final class SystemDictationPasteboard")
]
fixture = (
    r"""
import Foundation
// External boundaries only. No user settings, clipboard, app data, network or microphone.
final class NSPasteboard {
    static let general=NSPasteboard()
    enum Kind: Hashable { case string }
    typealias PasteboardType = Kind
    var changeCount = 0
    var writes=0; var succeeds=true
    var text="original user clipboard"
    var onSnapshot:(()->Void)?
    func clearContents() -> Int { text=""; changeCount+=1; return changeCount }
    func setString(_ text: String, forType: Kind) -> Bool { writes+=1; if succeeds { self.text=text }; return succeeds }
}
__COPY_PROTOCOLS__
@MainActor struct SystemDictationPasteboard: DictationPasteboard {
    var changeCount:Int { NSPasteboard.general.changeCount }
    func snapshot() -> [[NSPasteboard.PasteboardType:Data]]? {
        let saved=[[NSPasteboard.PasteboardType.string:Data(NSPasteboard.general.text.utf8)]]
        NSPasteboard.general.onSnapshot?()
        return saved
    }
    func replace(with text:String) -> PasteboardWriteResult {
        let ownership=NSPasteboard.general.clearContents()
        return .init(written:NSPasteboard.general.setString(text,forType:.string),ownership:ownership)
    }
    func restore(_ saved:[[NSPasteboard.PasteboardType:Data]]) {
        NSPasteboard.general.text=saved.first?[.string].map { String(decoding:$0,as:UTF8.self) } ?? ""
        NSPasteboard.general.changeCount+=1
    }
}
enum DiagnosticStage: String { case capture, transcription, cleanup, paste, history }
@MainActor final class DictationDiagnostics {
    static let shared = DictationDiagnostics()
    var enabled = true
}
enum DiagnosticReason: String {
    case ok, disabled, dispatched, superseded, emptyTranscription, transcriptionFailed, transcriptionStillRunning, cloudFallback
    case pasteUnconfirmed, targetChanged, fieldUnverified, unsafeField, accessibilityMissing
    case clipboardChanged, clipboardSnapshotFailed, clipboardWriteFailed, pasteEventFailed, pasteUnavailable, historyWriteFailed
    case insufficientCredits, unavailable, suspiciousOutput, timeout
}
enum PasteFailureDetail: String { case superseded, clipboardChanged, clipboardSnapshotFailed, clipboardWriteFailed, pasteEventFailed }
enum DeliveryStatus { case copyAvailable, targetChanged, fieldUnverified, unsafeField, accessibilityMissing, pasteDispatched, pasteUnconfirmed }
struct DictationDestination { let appName: String; let clipboardVersion: Int; var bundleID: String? = nil }
struct FixtureSettings {
    var didOnboard = true
    var autoPaste=true; var copyToClipboard=false; var shareAnalytics=true
    mutating func selectClipboardCopy(_ enabled: Bool) { copyToClipboard = enabled }
    var firstUseDate: Date?; var hotkeyLearnedAt: Date?
    func save() {}
}
@MainActor enum Paster {
    __COPY_METHOD__
    static var result=DeliveryStatus.copyAvailable
    static var onDelivery: (() -> Void)?
    static var whileAwaitingFocus: (() -> Void)?
    static var queued = false
    static var clipboardAttempts = 0
    static func deliver(_ text:String,allowClipboard:()->Bool,to:DictationDestination,isCurrent:()->Bool,
                        allowWindowOnlyPaste:Bool=true,returnBy:ContinuousClock.Instant?=nil,
                        keepOnClipboard:Bool=false,shouldKeep:()->Bool = { true },
                        onCopy:(()->Void)?=nil, onFocusWait:(Bool)->Void = { _ in },
                        onExtendedWait:()->Void = {}, onWait:(Bool)->Void = { _ in },
                        onFailure:(PasteFailureDetail)->Void = { _ in }) async -> DeliveryStatus {
        if let whileAwaitingFocus, returnBy != nil {
            onFocusWait(true)
            whileAwaitingFocus()
            onFocusWait(false)
            guard isCurrent() else { return .copyAvailable }
        }
        if allowClipboard() { clipboardAttempts += 1 }
        if queued { onWait(false) }
        if allowClipboard() && !keepOnClipboard && (result == .pasteDispatched || result == .pasteUnconfirmed) {
            onExtendedWait()
        }
        if result == .pasteDispatched || result == .pasteUnconfirmed { onWait(result == .pasteDispatched) }
        onDelivery?()
        if keepOnClipboard && shouldKeep() && result == .pasteDispatched && isCurrent() {
            _=NSPasteboard.general.clearContents()
            _=NSPasteboard.general.setString(text,forType:.string)
            onCopy?()
        }
        return result
    }
}
final class History {
    var rows:[String]=[]
    var firstDictationDay: Date? { nil }
    var missed:[UUID:String]=[:]
    var issues:[UUID:String]=[:]
    func notePasteIssue(_ reason:String, for id:UUID) { issues[id]=reason }
    var saves = true
    func record(app:String,text:String,words:Int,id:UUID,delivered:Bool) -> Bool {
        rows.append(text)
        if !delivered { missed[id]=text }
        return saves
    }
    func acknowledgeDelivery(_ id:UUID)->String? { missed.removeValue(forKey:id) }
}
final class Counters {
    enum Event { case dictationCompleted, pasteLastRequested, pasteDispatched, pasteUnconfirmed, transcriptionCompleted }
    var count=0
    func record(_ event:Event) { count+=1 }
}
@MainActor final class Analytics {
    var calls=0
    func syncIfDue(controller:AppController) { calls+=1 }
}
enum HUDState { case result(tail:String), recovery(String) }
final class HUD {
    var recoveryHints:[String]=[]
    var notices:[String]=[]
    var dwells:[Double]=[]
    var hidden=false
    func hide() { hidden=true }
    func show(_ state:HUDState,autoHideAfter:Double = 6) {
        if case let .recovery(hint)=state { recoveryHints.append(hint); notices.append(hint); dwells.append(autoHideAfter) }
        if case let .result(tail)=state { notices.append(tail); dwells.append(autoHideAfter) }
    }
}
@MainActor final class AppController {
    var discovery:[Counters.Event] = []
    func recordDiscovery(_ event: Counters.Event) { discovery.append(event) }
    struct Take { let id:UUID; let settings:FixtureSettings; var pasteReturnDeadline:ContinuousClock.Instant? }
    var take:Take?
    var diagnosticEvents: [DiagnosticReason] = []
    func reportDiagnostic(_ stage: DiagnosticStage, _ reason: DiagnosticReason,
                          take: Take? = nil, duration: Double = 0, engine: String = "unknown",
                          destination: DictationDestination? = nil, allowAutomatic: Bool = true) {
        if allowAutomatic { diagnosticEvents.append(reason) }
    }
    func transcriptionDiagnostic(_ error: Error) -> DiagnosticReason { .transcriptionFailed }
    var settings=FixtureSettings()
    enum FixtureShortcut { case off, commandShiftV }
    var pasteShortcut=FixtureShortcut.off
    var pasteLastID:UUID?
    var streamPartials=false
    var isWorking=false
    var dictationTask:Task<Void,Never>?
    var lifecycle=DictationLifecycle()
    let historyStore=History(); let usageCounters=Counters(); let analyticsClient=Analytics(); let hud=HUD()
    var producedRaw:(id:UUID,text:String)?
    var lastError:String?; var lastTranscript:String?; var partialTranscript:String?
    __METHODS__
    func probe(_ text:String="synthetic text", captured:FixtureSettings?=nil,
               returnBy:ContinuousClock.Instant?=nil) async -> UUID {
        let id=lifecycle.begin()
        let capturedTake=Take(id:id,settings:captured ?? settings,pasteReturnDeadline:returnBy)
        take=capturedTake
        await deliver(text,take:capturedTake,destination:DictationDestination(appName:"Synthetic browser",clipboardVersion:NSPasteboard.general.changeCount),label:"Raw transcript")
        return id
    }
}
@main struct Probe {
    @MainActor static func main() async {
        func require(_ value:Bool,_ message:String) { if !value { print("FAIL: \(message)"); exit(1) } }
        let c=AppController(); c.settings.autoPaste=false; c.settings.copyToClipboard=false
        _ = await c.probe()
        require(c.historyStore.rows==["synthetic text"] && c.usageCounters.count==0 && c.analyticsClient.calls==0 && c.settings.firstUseDate==nil && c.lastTranscript==nil,
            "a missed paste belongs in History without claiming successful delivery")
        require(c.lifecycle.pending.count==1 && c.hud.hidden && c.hud.notices.isEmpty,
                "History-only dictation must remain available without a popup")
        require(c.diagnosticEvents.contains(.disabled) && c.diagnosticEvents.contains(.ok), "disabled paste and successful History need an accurate manual trace")
        require(c.discovery.isEmpty, "disabled auto-paste must not count as a command")
        let lost=AppController(); lost.historyStore.saves=false
        _ = await lost.probe()
        require(lost.diagnosticEvents.contains(.historyWriteFailed) && lost.diagnosticEvents.contains(.pasteUnavailable), "failed History and paste need distinct reports")
        let item=c.lifecycle.pending[0]
        NSPasteboard.general.succeeds=false
        c.copyPending(item)
        require(c.usageCounters.count==0 && c.settings.firstUseDate==nil,"failed Copy marked completion")
        require(NSPasteboard.general.text=="original user clipboard","failed explicit Copy destroyed the prior clipboard")
        NSPasteboard.general.succeeds=true
        c.copyPending(item)
        require(c.historyStore.rows==[item.text] && c.usageCounters.count==1 && c.analyticsClient.calls==1 && c.settings.firstUseDate != nil && c.lastTranscript==item.text,"explicit Copy must complete exactly once")
        require(c.hud.dwells.last! <= 1,"successful Copy receipt must clear quickly")
        c.copyPending(item)
        require(c.usageCounters.count==1 && c.analyticsClient.calls==1,"repeated Copy double-counted a take")
        c.lifecycle.removePending(item.id)
        let writes=NSPasteboard.general.writes
        c.copyPending(item)
        require(NSPasteboard.general.writes==writes,"stale dismissed Copy still changes clipboard")
        let auto=AppController(); auto.settings.selectClipboardCopy(true); auto.settings.autoPaste=false
        _=NSPasteboard.general.clearContents(); _=NSPasteboard.general.setString("older copy",forType:.string)
        _ = await auto.probe("final rewritten text")
        require(NSPasteboard.general.text=="final rewritten text" && auto.historyStore.rows==["final rewritten text"] &&
                auto.lastTranscript=="final rewritten text" && auto.usageCounters.count==1 &&
                auto.hud.hidden && auto.hud.notices.isEmpty,
                "opted-in Copy must finish a take even when automatic paste is off")
        auto.copyPending(auto.lifecycle.pending[0])
        require(auto.usageCounters.count==1, "explicit Copy after automatic copy must not count twice")
        let newer=AppController(); newer.settings.selectClipboardCopy(true); newer.settings.autoPaste=false
        NSPasteboard.general.onSnapshot={ NSPasteboard.general.text="newer user copy"; NSPasteboard.general.changeCount+=1 }
        _ = await newer.probe("must not overwrite")
        NSPasteboard.general.onSnapshot=nil
        require(NSPasteboard.general.text=="newer user copy" && newer.usageCounters.count==0 &&
                newer.lifecycle.pending.count==1 && newer.hud.hidden && newer.hud.notices.isEmpty,
                "automatic Copy must preserve another copy made during snapshot")
        let disabledWhileCopying=AppController(); disabledWhileCopying.settings.selectClipboardCopy(true); disabledWhileCopying.settings.autoPaste=false
        NSPasteboard.general.onSnapshot={ disabledWhileCopying.settings.copyToClipboard=false }
        _ = await disabledWhileCopying.probe("sensitive result")
        NSPasteboard.general.onSnapshot=nil
        require(NSPasteboard.general.text=="newer user copy" && disabledWhileCopying.usageCounters.count==0 &&
                disabledWhileCopying.lifecycle.pending.count==1,
                "turning Copy off during a snapshot must prevent the clipboard write")
        for outcome in [DeliveryStatus.pasteUnconfirmed, .targetChanged, .unsafeField, .fieldUnverified, .accessibilityMissing, .copyAvailable] {
            for copy in [false, true] {
                let silent=AppController()
                silent.settings.copyToClipboard=copy
                Paster.result=outcome
                let id=await silent.probe()
                require(silent.hud.hidden && silent.hud.notices.isEmpty,
                        "unexpected completion message for \(outcome), copy=\(copy)")
                require(silent.historyStore.rows==["synthetic text"] && silent.historyStore.issues[id] != nil,
                        "silent failures must remain recoverable in History")
            }
        }
        let blocked=AppController(); blocked.settings.copyToClipboard=false; Paster.result = .targetChanged
        _ = await blocked.probe()
        require(blocked.historyStore.rows==["synthetic text"] && blocked.settings.firstUseDate==nil && blocked.analyticsClient.calls==0 && blocked.lastTranscript==nil && blocked.lifecycle.pending.count==1,"targetChanged falsely completed")
        require(blocked.historyStore.issues[blocked.lifecycle.pending[0].id] == "targetChanged", "History lost the focus change")
        let unread=AppController(); Paster.result = .pasteUnconfirmed
        Paster.onDelivery = {
            require(unread.historyStore.rows == ["Unread dictation"] && unread.usageCounters.count == 0,
                    "History must be available while a slow paste is still unconfirmed")
        }
        let unreadID = await unread.probe("Unread dictation")
        Paster.onDelivery=nil
        require(unread.discovery == [.pasteDispatched, .pasteUnconfirmed] && unread.diagnosticEvents.last == .pasteUnconfirmed,
                "an unread command needs one dispatch, one unconfirmed outcome and an automatic failure diagnostic")
        require(unread.historyStore.rows==["Unread dictation"] && unread.usageCounters.count==0 &&
                unread.lastTranscript==nil && unread.pasteLastID==unreadID &&
                unread.hud.hidden && unread.hud.notices.isEmpty,
                "unread paste needs recovery without claiming delivery")
        unread.historyCopied(unreadID)
        unread.historyCopied(unreadID)
        require(unread.historyStore.issues[unreadID] == "pasteUnconfirmed", "manual Copy erased the original miss")
        require(c.historyStore.issues.isEmpty, "disabled paste is not a failed insertion")
        require(unread.discovery == [.pasteDispatched, .pasteUnconfirmed], "Copy cannot backfill paste counts")
        require(unread.usageCounters.count==1 && unread.historyStore.rows.count==1,
                "recovering an unread paste must count once")
        let waiting=AppController(); waiting.isWorking=true
        Paster.result = .pasteDispatched
        Paster.whileAwaitingFocus = {
            require(waiting.historyStore.rows == ["Ready while away"] && waiting.usageCounters.count == 0 &&
                    !waiting.isWorking && waiting.hud.hidden && waiting.hud.notices.isEmpty,
                    "History and manual recovery must be ready before focus returns")
        }
        _ = await waiting.probe("Ready while away", returnBy: .now.advanced(by: .seconds(25)))
        require(waiting.historyStore.rows.count == 1 && waiting.usageCounters.count == 1,
                "a returned paste acknowledges the immediate History row")
        let manualWhileAway=AppController()
        Paster.whileAwaitingFocus = { manualWhileAway.historyCopied(manualWhileAway.take!.id) }
        Paster.onDelivery = { require(false, "manual History Copy must cancel the pending automatic paste") }
        _ = await manualWhileAway.probe("Copied while away", returnBy: .now.advanced(by: .seconds(25)))
        require(manualWhileAway.historyStore.rows == ["Copied while away"] &&
                manualWhileAway.usageCounters.count == 1 && manualWhileAway.pasteLastID == nil,
                "manual History Copy keeps the original row and disarms auto-paste")
        Paster.whileAwaitingFocus=nil; Paster.onDelivery=nil; Paster.result = .pasteUnconfirmed
        let retained = AppController()
        retained.settings.selectClipboardCopy(true)
        _ = await retained.probe("Retained copy")
        require(retained.hud.hidden && retained.hud.notices.isEmpty &&
                NSPasteboard.general.text == "Retained copy" && retained.historyStore.rows == ["Retained copy"],
                "an unconfirmed paste with Copy enabled must quietly retain the copy")
        let replaced = AppController()
        replaced.settings.selectClipboardCopy(true)
        Paster.onDelivery = { NSPasteboard.general.text = "newer copy"; NSPasteboard.general.changeCount += 1 }
        _ = await replaced.probe("Unconfirmed")
        Paster.onDelivery = nil
        require(replaced.hud.hidden && replaced.hud.notices.isEmpty &&
                NSPasteboard.general.text == "newer copy" && replaced.usageCounters.count == 0,
                "an unconfirmed paste must not recommend pasting an unrelated copy")
        let nextTake=AppController()
        Paster.onDelivery={ _ = nextTake.lifecycle.begin() }
        _ = await nextTake.probe("Previous final text")
        Paster.onDelivery=nil
        require(nextTake.discovery == [.pasteDispatched, .pasteUnconfirmed] && nextTake.diagnosticEvents.last == .pasteUnconfirmed,
                "starting another recording must not hide a previously sent but unread command")
        let optedOut=AppController()
        optedOut.settings.shareAnalytics=false
        DictationDiagnostics.shared.enabled=false
        Paster.onDelivery={
            optedOut.settings.shareAnalytics=true
            DictationDiagnostics.shared.enabled=true
        }
        _ = await optedOut.probe()
        Paster.onDelivery=nil
        require(optedOut.discovery.isEmpty && !optedOut.diagnosticEvents.contains(.pasteUnconfirmed),
                "opting in during a paste must not report its earlier command")
        require(nextTake.historyStore.rows==["Previous final text"] && nextTake.usageCounters.count==0 &&
                nextTake.lifecycle.interrupted.isEmpty && !nextTake.hud.hidden && nextTake.hud.notices.isEmpty &&
                nextTake.lastTranscript==nil && nextTake.pasteLastID==nil,
                "a second recording during an unread paste must preserve only the prior History entry")
        let unavailable=AppController(); unavailable.settings.copyToClipboard=false; Paster.result = .fieldUnverified
        _=NSPasteboard.general.clearContents(); _=NSPasteboard.general.setString("previous copy",forType:.string)
        _ = await unavailable.probe("final text for unverified editor")
        require(NSPasteboard.general.text=="previous copy" &&
                unavailable.historyStore.rows==["final text for unverified editor"] && unavailable.usageCounters.count==0 &&
                !unavailable.lifecycle.pending[0].completed && unavailable.historyStore.issues[unavailable.lifecycle.pending[0].id] == "fieldUnverified",
                "unknown editor must keep the clipboard even with the recovery shortcut off")
        let disabled=AppController()
        let captured=disabled.settings
        disabled.settings.autoPaste=false
        Paster.result = .pasteDispatched
        _ = await disabled.probe("do not paste", captured:captured)
        require(disabled.historyStore.rows==["do not paste"] && !disabled.lifecycle.pending[0].completed,
                "switching off automatic paste before delivery must leave text for manual review")
        let unsafe=AppController(); Paster.result = .unsafeField
        _=NSPasteboard.general.clearContents(); _=NSPasteboard.general.setString("protected user copy",forType:.string)
        let unsafeWrites=NSPasteboard.general.writes
        _ = await unsafe.probe("synthetic secure-field dictation")
        require(NSPasteboard.general.text=="protected user copy" && NSPasteboard.general.writes==unsafeWrites &&
                unsafe.historyStore.rows==["synthetic secure-field dictation"] && unsafe.lifecycle.pending.count==1 &&
                !unsafe.lifecycle.pending[0].completed && unsafe.historyStore.issues[unsafe.lifecycle.pending[0].id] == "unsafeField",
                "known unsafe focus must not automatically copy or complete with Copy off")
        unsafe.copyPending(unsafe.lifecycle.pending[0])
        require(NSPasteboard.general.text=="synthetic secure-field dictation" &&
                unsafe.historyStore.rows==["synthetic secure-field dictation"],
                "explicit Copy must remain available for known unsafe focus")
        let changedClipboard=AppController(); Paster.result = .fieldUnverified
        _=NSPasteboard.general.clearContents(); _=NSPasteboard.general.setString("newer user copy",forType:.string)
        NSPasteboard.general.onSnapshot={ NSPasteboard.general.changeCount+=1 }
        _ = await changedClipboard.probe("do not overwrite newer copy")
        NSPasteboard.general.onSnapshot=nil
        require(NSPasteboard.general.text=="newer user copy" && changedClipboard.historyStore.rows==["do not overwrite newer copy"] &&
                changedClipboard.lifecycle.pending.count==1 && !changedClipboard.lifecycle.pending[0].completed,
                "editor fallback must not replace clipboard changed during snapshot or mark completion")
        let denied=AppController(); denied.settings.copyToClipboard=false; Paster.result = .accessibilityMissing
        _ = await denied.probe()
        require(denied.lifecycle.pending.count==1 && denied.historyStore.issues[denied.lifecycle.pending[0].id] == "accessibilityMissing",
                "History must retain the missing permission reason")
        require(denied.historyStore.rows==["synthetic text"] && denied.lastTranscript==nil,"missing Accessibility falsely marked paste dispatched")
        let batch=AppController()
        let beforeBatch=NSPasteboard.general.text
        for index in 0..<100 { _ = await batch.probe("Missed \(index)") }
        require(batch.historyStore.rows == (0..<100).map { "Missed \($0)" } &&
                batch.lifecycle.pending.count == 1 && batch.lifecycle.interrupted.isEmpty &&
                batch.usageCounters.count == 0 && NSPasteboard.general.text == beforeBatch,
                "missed pastes must be saved once each without a review queue or clipboard writes")
        let manual=AppController()
        let firstMiss=await manual.probe("Missed yesterday")
        _ = await manual.probe("Another missed paste")
        manual.historyCopied(firstMiss)
        manual.historyCopied(firstMiss)
        require(manual.usageCounters.count == 1 && manual.settings.firstUseDate != nil &&
                manual.settings.hotkeyLearnedAt != nil && manual.lastTranscript == "Missed yesterday" &&
                manual.historyStore.rows.count == 2 && manual.analyticsClient.calls == 1,
                "manual History recovery must count once after the latest take changed")
        let copyBlocked=AppController(); copyBlocked.settings.selectClipboardCopy(true); Paster.result = .targetChanged
        _ = await copyBlocked.probe("final result after focus change")
        require(copyBlocked.historyStore.rows==["final result after focus change"] &&
                NSPasteboard.general.text=="final result after focus change" &&
                copyBlocked.historyStore.issues[copyBlocked.lifecycle.pending[0].id] == "targetChanged" &&
                copyBlocked.hud.hidden && copyBlocked.hud.notices.isEmpty,
                "failed automatic paste must still copy the final result without claiming insertion")
        let pasteOnly=AppController(); Paster.result = .pasteDispatched
        let priorClipboardAttempts = Paster.clipboardAttempts
        _=NSPasteboard.general.clearContents(); _=NSPasteboard.general.setString("default protected copy",forType:.string)
        Paster.onDelivery = {
            require(pasteOnly.historyStore.rows == ["synthetic text"], "History must not wait for clipboard restore")
        }
        _ = await pasteOnly.probe()
        Paster.onDelivery=nil
        require(pasteOnly.hud.hidden && pasteOnly.hud.notices.isEmpty,
                "successful direct insertion must dismiss processing without a popup")
        require(pasteOnly.discovery == [.pasteDispatched] && pasteOnly.diagnosticEvents.last == .dispatched,
                "a dispatched paste is a single command, never a claim that text was inserted")
        require(!pasteOnly.settings.copyToClipboard && pasteOnly.settings.autoPaste &&
                NSPasteboard.general.text=="default protected copy" && pasteOnly.usageCounters.count==1,
                "default Copy OFF must preserve automatic paste and the prior clipboard")
        require(Paster.clipboardAttempts == priorClipboardAttempts,
                "Copy OFF must never offer the dictation to the clipboard, even temporarily")
        let queued=AppController(); Paster.queued=true
        _ = await queued.probe("Second")
        require(queued.historyStore.rows==["Second"] && queued.usageCounters.count==1 &&
                queued.lastTranscript=="Second" && queued.historyStore.missed.isEmpty,
                "a queued result must be acknowledged once without another History row")
        let rapid=AppController(); Paster.result = .copyAvailable
        Paster.onDelivery={ _ = rapid.lifecycle.begin() }
        _ = await rapid.probe("Finished before next hotkey")
        Paster.onDelivery=nil; Paster.queued=false
        require(rapid.historyStore.rows==["Finished before next hotkey"] && rapid.usageCounters.count==0 &&
                rapid.hud.notices.isEmpty && rapid.pasteLastID==nil && rapid.lifecycle.interrupted.isEmpty,
                "a superseded queued result must survive in History without claiming delivery")
        _ = rapid.lifecycle.begin()
        require(rapid.lifecycle.pending.isEmpty, "finished results must leave memory on the next take")
        let removed=AppController(); Paster.result = .pasteDispatched
        Paster.onDelivery = { removed.lifecycle.clearResults(); removed.historyStore.rows=[] }
        _ = await removed.probe("removed")
        Paster.onDelivery=nil
        require(removed.historyStore.rows.isEmpty && removed.lifecycle.pending.isEmpty &&
                removed.hud.hidden && removed.hud.notices.isEmpty &&
                removed.pasteLastID==nil && removed.lastTranscript==nil,
                "clearing History during the clipboard wait must not restore the item")
        let cleared=AppController(); Paster.result = .pasteUnconfirmed
        Paster.onDelivery = { cleared.lifecycle.clearResults(); cleared.historyStore.rows=[]; _ = cleared.lifecycle.begin() }
        _ = await cleared.probe("removed before next recording")
        Paster.onDelivery=nil
        require(cleared.hud.notices.isEmpty && !cleared.hud.hidden && cleared.historyStore.rows.isEmpty,
                "clearing a previous result must not hide the newer recording")
        let pasted=AppController(); pasted.settings.selectClipboardCopy(true); Paster.result = .pasteDispatched
        _ = await pasted.probe()
        require(pasted.usageCounters.count==1 && pasted.analyticsClient.calls==1 && pasted.lastTranscript=="synthetic text","paste dispatch did not complete")
        require(NSPasteboard.general.text=="synthetic text" && pasted.hud.hidden && pasted.hud.notices.isEmpty,
                "automatic paste with Copy on must leave the finished text copied without a popup")
        let disabledDuringPaste=AppController(); disabledDuringPaste.settings.selectClipboardCopy(true)
        _=NSPasteboard.general.clearContents(); _=NSPasteboard.general.setString("protected prior copy",forType:.string)
        Paster.onDelivery={ disabledDuringPaste.settings.copyToClipboard=false }
        _ = await disabledDuringPaste.probe("do not retain")
        Paster.onDelivery=nil
        require(NSPasteboard.general.text=="protected prior copy" && disabledDuringPaste.usageCounters.count==1 &&
                disabledDuringPaste.hud.hidden && disabledDuringPaste.hud.notices.isEmpty,
                "turning Copy off during paste must keep the old clipboard and finish quietly")
        pasted.copyPending(pasted.lifecycle.pending[0])
        require(pasted.usageCounters.count==1,"copy after dispatch double-counted")
        let privateTake=AppController(); privateTake.settings.shareAnalytics=false
        _ = await privateTake.probe()
        require(privateTake.usageCounters.count==1 && privateTake.analyticsClient.calls==0,"opt-out must retain local counters without sync")
        let superseded=AppController()
        Paster.onDelivery={ superseded.lifecycle.invalidate() }
        _ = await superseded.probe()
        require(superseded.usageCounters.count==1 && superseded.lifecycle.pending.count==1 && superseded.lastTranscript==nil && superseded.hud.notices.isEmpty,"dispatched take superseded during wait lost completion or overwrote current UI")
        print("PASS: production controller pending vs delivered, failed/successful/repeated/stale Copy, opt-in sync, opt-out local count and superseded dispatch")
    }
}
""".replace("__METHODS__", methods)
    .replace("__COPY_PROTOCOLS__", copy_protocols)
    .replace("__COPY_METHOD__", copy_method)
)
if __name__ == "__main__":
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
