#!/usr/bin/env python3
"""Opt-in real-Mac browser activation → production mode-menu QA.

Uses an already running browser, reads only process identity, never its content.
The QA app owns a fake in-memory controller; production settings are not loaded.
"""

# Embedded Swift fixtures preserve their source formatting; Python line length does not apply.
# ruff: noqa: E501

import plistlib
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[2]
sources = root / "native/Sources/OpenVoiceFlow"
scratch = root / ".build/release-blockers/browser-ui"
scratch.mkdir(parents=True, exist_ok=True)


def member(path, signature):
    text = path.read_text()
    start = text.index(signature)
    opening = text.index("{", start)
    depth = 0
    for end in range(opening, len(text)):
        if text[end] == "{":
            depth += 1
        elif text[end] == "}":
            depth -= 1
            if depth == 0:
                return text[start : end + 1]
    raise AssertionError(signature)


mode = member(sources / "RewriteRouting.swift", "enum RewriteMode:")
setter = member(sources / "AppController.swift", "func setRewriteMode(")
fixture = r"""
import AppKit
import SwiftUI
import ApplicationServices
__MODE__
enum Backend { case none, onDevice }
struct Settings {
    var backend = Backend.onDevice
    var rewriteMode = RewriteMode.automatic
    var appRewriteModes:[String:RewriteMode]=[:]
    func save() {} // This fixture must never write installed settings.
}
enum RewriteRouting {
    static func resolve(bundleID:String?,settings:Settings)->RewriteMode { .humanProse }
}
enum FixtureUsageEvent { case settingsRewriteModeChanged }
@MainActor final class AppController:ObservableObject {
    func recordDiscovery(_ event: FixtureUsageEvent) {}
    @Published var settings=Settings()
    __SETTER__
}
@MainActor final class Delegate:NSObject,NSApplicationDelegate {
    let tracker=RewriteTargetTracker()
    let controller=AppController()
    var window:NSWindow!
    var previous:NSRunningApplication?
    func applicationDidFinishLaunching(_ notification:Notification) {
        guard AXIsProcessTrusted() else { print("BLOCKED: AX permission unavailable; no prompt requested"); exit(2) }
        previous=NSWorkspace.shared.frontmostApplication
        Task { await run() }
    }
    func finish(_ code:Int32,_ message:String)->Never {
        print(message)
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() { previous?.activate(options:[]) }
        window?.orderOut(nil)
        exit(code)
    }
    func pause() async { try? await Task.sleep(for:.milliseconds(100)) }
    func attribute(_ element:AXUIElement,_ key:String)->CFTypeRef? {
        var out:CFTypeRef?
        return AXUIElementCopyAttributeValue(element,key as CFString,&out) == .success ? out:nil
    }
    func find(_ root:AXUIElement,where predicate:(AXUIElement)->Bool,depth:Int=0)->AXUIElement? {
        guard depth<16 else { return nil }
        if predicate(root) { return root }
        for child in attribute(root,kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            if let hit=find(child,where:predicate,depth:depth+1) { return hit }
        }
        return nil
    }
    func run() async {
        let ids=["com.apple.Safari","com.google.Chrome","com.brave.Browser","com.microsoft.edgemac"]
        guard let browser=ids.compactMap({NSRunningApplication.runningApplications(withBundleIdentifier:$0).first}).first,
              let bundleID=browser.bundleIdentifier else { finish(2,"BLOCKED: no supported browser already running; none launched") }
        browser.activate(options:[])
        for _ in 0..<20 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == browser.processIdentifier && tracker.selection?.bundleID == bundleID { break }
            await pause()
        }
        guard tracker.selection?.bundleID == bundleID else { finish(2,"BLOCKED: browser activation not observed") }
        window=NSWindow(contentRect:NSRect(x:160,y:160,width:760,height:220),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.title="Synthetic rewrite-target QA"
        window.contentView=NSHostingView(rootView:VStack { RewriteModeMenu(controller:controller,tracker:tracker) }.padding(20))
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
        for _ in 0..<20 {
            if tracker.selection?.lastActive == true && NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() { break }
            await pause()
        }
        await pause()
        guard tracker.selection?.bundleID == bundleID && tracker.selection?.lastActive == true else { finish(1,"FAIL: opening own UI lost the browser target") }
        let app=AXUIElementCreateApplication(getpid())
        guard let raw=attribute(app,kAXFocusedWindowAttribute),CFGetTypeID(raw)==AXUIElementGetTypeID() else { finish(2,"BLOCKED: QA window unavailable") }
        let axWindow=raw as! AXUIElement
        guard let menu=find(axWindow,where:{
            let title=attribute($0,kAXTitleAttribute) as? String ?? ""
            return title.contains("Rewrite mode") && title.contains(bundleID)
        }) else { finish(1,"FAIL: rendered production menu does not disclose browser identity") }
        guard AXUIElementPerformAction(menu,kAXPressAction as CFString)==.success else { finish(2,"BLOCKED: QA menu could not open") }
        await pause()
        let choice=find(menu,where:{attribute($0,kAXTitleAttribute) as? String == RewriteMode.aiPrompt.label})
            ?? find(app,where:{attribute($0,kAXTitleAttribute) as? String == RewriteMode.aiPrompt.label})
        guard let choice else { finish(2,"BLOCKED: QA menu action not exposed by AX") }
        guard AXUIElementPerformAction(choice,kAXPressAction as CFString)==.success else { finish(2,"BLOCKED: QA action could not be selected") }
        for _ in 0..<10 {
            if controller.settings.appRewriteModes[bundleID] == .aiPrompt { break }
            await pause()
        }
        print("QA action role:", attribute(choice,kAXRoleAttribute) as? String ?? "unknown", "stored:", controller.settings.appRewriteModes, "global:", controller.settings.rewriteMode)
        guard controller.settings.appRewriteModes == [bundleID:.aiPrompt] && controller.settings.rewriteMode == .automatic else { finish(1,"FAIL: production menu changed wrong/global target") }
        finish(0,"PASS REAL-MAC: \(bundleID) → own QA window → named production menu → app-only AI Prompt; browser contents and installed settings untouched")
    }
}
@main struct BrowserTargetFixture {
    static func main() {
        let app=NSApplication.shared; app.setActivationPolicy(.regular)
        let delegate=Delegate(); app.delegate=delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
""".replace("__MODE__", mode).replace("__SETTER__", setter)
# Swift requires whitespace between equality and enum shorthand.
fixture = fixture.replace(")==.success", ") == .success")
path = scratch / "BrowserTargetFixture.swift"
path.write_text(fixture)
app = scratch / "BrowserTargetFixture.app"
executable = app / "Contents/MacOS/BrowserTargetFixture"
executable.parent.mkdir(parents=True, exist_ok=True)
(app / "Contents/Info.plist").write_bytes(
    plistlib.dumps(
        {
            "CFBundleIdentifier": "app.openvoiceflow.qa.browsertarget",
            "CFBundleExecutable": "BrowserTargetFixture",
            "CFBundlePackageType": "APPL",
            "LSUIElement": True,
        }
    )
)
subprocess.run(
    [
        "swiftc",
        str(sources / "RewriteTargetTracker.swift"),
        str(sources / "RewriteModeMenu.swift"),
        str(path),
        "-o",
        str(executable),
    ],
    check=True,
)
result = subprocess.run([str(executable)], capture_output=True, text=True, timeout=20)
print(result.stdout, end="")
print(result.stderr, end="")
raise SystemExit(result.returncode)
