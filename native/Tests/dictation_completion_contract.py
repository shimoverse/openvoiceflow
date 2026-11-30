#!/usr/bin/env python3
"""Execute exact production completion/Copy methods with in-memory I/O boundaries."""
from pathlib import Path
import subprocess
root=Path(__file__).resolve().parents[2]
scratch=root/'.build/release-blockers/completion'
scratch.mkdir(parents=True,exist_ok=True)
source=(root/'native/Sources/OpenVoiceFlow/AppController.swift').read_text()
def member(signature, optional=False):
    if signature not in source and optional: return ''
    start=source.index(signature); opening=source.index('{',start); depth=0
    for end in range(opening,len(source)):
        if source[end]=='{': depth+=1
        elif source[end]=='}':
            depth-=1
            if depth==0: return source[start:end+1]
    raise AssertionError(signature)
methods='\n'.join(member(s,optional) for s,optional in [
    ('private func deliver(',False),('func copyPending(',False),('private func markFirstSuccess()',False),
    ('private func completePending(',True)])
fixture=r'''
import Foundation
// External boundaries only. No user settings, clipboard, app data, network or microphone.
final class NSPasteboard {
    static let general=NSPasteboard()
    enum Kind { case string }
    var writes=0; var succeeds=true
    func clearContents() {}
    func setString(_ text: String, forType: Kind) -> Bool { writes+=1; return succeeds }
}
enum DeliveryStatus { case copyAvailable, targetChanged, pasteDispatched }
struct DictationDestination { let appName: String }
struct FixtureSettings {
    var autoPaste=true; var shareAnalytics=true
    var firstUseDate: Date?; var hotkeyLearnedAt: Date?
    func save() {}
}
@MainActor enum Paster {
    static var result=DeliveryStatus.copyAvailable
    static var onDelivery: (() -> Void)?
    static func deliver(_ text:String,to:DictationDestination,isCurrent:()->Bool) async -> DeliveryStatus {
        onDelivery?(); return result
    }
}
final class History {
    var rows:[String]=[]
    var firstDictationDay: Date? { nil }
    func record(app:String,text:String,words:Int) { rows.append(text) }
}
final class Counters {
    enum Event { case dictationCompleted }
    var count=0
    func record(_ event:Event) { count+=1 }
}
@MainActor final class Analytics {
    var calls=0
    func syncIfDue(controller:AppController) { calls+=1 }
}
enum HUDState { case result(tail:String) }
final class HUD {
    var notices:[String]=[]
    func show(_ state:HUDState,autoHideAfter:Double) { if case let .result(tail)=state { notices.append(tail) } }
}
@MainActor final class AppController {
    struct Take { let id:UUID; let settings:FixtureSettings }
    var settings=FixtureSettings()
    var lifecycle=DictationLifecycle()
    let historyStore=History(); let usageCounters=Counters(); let analyticsClient=Analytics(); let hud=HUD()
    var producedRaw:(id:UUID,text:String)?
    var lastError:String?; var lastTranscript:String?; var partialTranscript:String?
    __METHODS__
    func probe(_ text:String="synthetic text") async -> UUID {
        let id=lifecycle.begin()
        await deliver(text,take:Take(id:id,settings:settings),destination:DictationDestination(appName:"Synthetic browser"),label:"Raw transcript")
        return id
    }
}
@main struct Probe {
    @MainActor static func main() async {
        func require(_ value:Bool,_ message:String) { if !value { print("FAIL: \(message)"); exit(1) } }
        let c=AppController(); c.settings.autoPaste=false
        _ = await c.probe()
        require(c.historyStore.rows.isEmpty && c.usageCounters.count==0 && c.analyticsClient.calls==0 && c.settings.firstUseDate==nil && c.lastTranscript==nil,
            "copyAvailable marked insertion/first success/history before explicit Copy")
        require(c.lifecycle.pending.count==1 && c.hud.notices.last!.contains("ready to copy"),"pending text/accurate notice missing")
        let item=c.lifecycle.pending[0]
        NSPasteboard.general.succeeds=false
        c.copyPending(item)
        require(c.usageCounters.count==0 && c.settings.firstUseDate==nil,"failed Copy marked completion")
        NSPasteboard.general.succeeds=true
        c.copyPending(item)
        require(c.historyStore.rows==[item.text] && c.usageCounters.count==1 && c.analyticsClient.calls==1 && c.settings.firstUseDate != nil && c.lastTranscript==item.text,"explicit Copy must complete exactly once")
        c.copyPending(item)
        require(c.usageCounters.count==1 && c.analyticsClient.calls==1,"repeated Copy double-counted a take")
        c.lifecycle.removePending(item.id)
        let writes=NSPasteboard.general.writes
        c.copyPending(item)
        require(NSPasteboard.general.writes==writes,"stale dismissed Copy still changes clipboard")
        let blocked=AppController(); Paster.result = .targetChanged
        _ = await blocked.probe()
        require(blocked.historyStore.rows.isEmpty && blocked.settings.firstUseDate==nil && blocked.analyticsClient.calls==0 && blocked.lastTranscript==nil && blocked.lifecycle.pending.count==1,"targetChanged falsely completed")
        let pasted=AppController(); Paster.result = .pasteDispatched
        _ = await pasted.probe()
        require(pasted.usageCounters.count==1 && pasted.analyticsClient.calls==1 && pasted.lastTranscript=="synthetic text","paste dispatch did not complete")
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
'''.replace('__METHODS__',methods)
(scratch/'Probe.swift').write_text(fixture)
subprocess.run(['swiftc',str(root/'native/Sources/OpenVoiceFlow/DictationLifecycle.swift'),str(scratch/'Probe.swift'),'-o',str(scratch/'probe')],check=True)
raise SystemExit(subprocess.run([str(scratch/'probe')]).returncode)
