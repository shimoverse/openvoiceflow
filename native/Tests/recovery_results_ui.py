#!/usr/bin/env python3
"""Render production recovery views using synthetic in-memory entries only."""

# Embedded Swift fixtures preserve their source formatting; Python line length does not apply.
# ruff: noqa: E501

import plistlib
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[2]
sources = root / "native/Sources/OpenVoiceFlow"
scratch = root / ".build/release-blockers/results-ui"
scratch.mkdir(parents=True, exist_ok=True)
fixture = r"""
import AppKit
import SwiftUI
import ApplicationServices
@MainActor final class AppController:ObservableObject {
    @Published var lifecycle=DictationLifecycle()
    init() {
        let waiting=UUID(), copied=UUID()
        lifecycle.recover("Synthetic waiting text",operation:waiting,notice:"Raw transcript ready to copy")
        lifecycle.recover("Synthetic copied text",operation:copied,notice:"Raw transcript ready to copy")
        _ = lifecycle.markRecorded(copied)
    }
    func copyPending(_ item:DictationLifecycle.Pending) {}
    func dismissPending(_ id:UUID) {}
}
@MainActor final class Delegate:NSObject,NSApplicationDelegate {
    let controller=AppController()
    var window:NSWindow!
    var previous:NSRunningApplication?
    func applicationDidFinishLaunching(_ notification:Notification) {
        guard AXIsProcessTrusted() else { print("BLOCKED: recovery UI AX unavailable; no prompt requested"); exit(2) }
        previous=NSWorkspace.shared.frontmostApplication
        window=NSWindow(contentRect:NSRect(x:160,y:160,width:650,height:650),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.title="Synthetic recovery-view QA"
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
        Task { await run() }
    }
    func finish(_ code:Int32) -> Never {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier==getpid() { previous?.activate(options:[]) }
        window.orderOut(nil); exit(code)
    }
    func strings() -> [String] {
        func get(_ element:AXUIElement,_ key:String)->CFTypeRef? {
            var value:CFTypeRef?
            return AXUIElementCopyAttributeValue(element,key as CFString,&value) == .success ? value:nil
        }
        let app=AXUIElementCreateApplication(getpid())
        guard let raw=get(app,kAXFocusedWindowAttribute),CFGetTypeID(raw)==AXUIElementGetTypeID() else {
            print("BLOCKED: recovery fixture window unavailable"); finish(2)
        }
        var result:[String]=[]
        func visit(_ element:AXUIElement,_ depth:Int) {
            guard depth<18 else { return }
            for key in [kAXTitleAttribute,kAXValueAttribute,kAXDescriptionAttribute] {
                if let value=get(element,key) as? String { result.append(value) }
            }
            for child in get(element,kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(child,depth+1) }
        }
        visit(raw as! AXUIElement,0)
        return result
    }
    func run() async {
        window.contentView=NSHostingView(rootView:InterruptedDictations(controller:controller))
        try? await Task.sleep(for:.milliseconds(250))
        let labels=strings()
        guard labels.contains(where:{$0.contains("Interrupted dictations")}),
              !labels.contains("Dismiss"), !labels.contains("Copy"), !labels.contains("Synthetic copied text") else {
            print("FAIL: History should have one collapsed section for interrupted text"); finish(1)
        }
        controller.lifecycle.clearResults()
        try? await Task.sleep(for:.milliseconds(250))
        guard !strings().contains(where:{$0.contains("Interrupted dictations")}) else { finish(1) }
        print("PASS: interrupted speech stays collapsed in History, with no results queue")
        finish(0)
    }
}
@main struct ResultsFixture {
    static func main() {
        let app=NSApplication.shared; app.setActivationPolicy(.regular)
        let delegate=Delegate(); app.delegate=delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
"""
path = scratch / "ResultsFixture.swift"
path.write_text(fixture)
app = scratch / "ResultsFixture.app"
exe = app / "Contents/MacOS/ResultsFixture"
exe.parent.mkdir(parents=True, exist_ok=True)
(app / "Contents/Info.plist").write_bytes(
    plistlib.dumps(
        {
            "CFBundleIdentifier": "app.openvoiceflow.qa.results",
            "CFBundleExecutable": "ResultsFixture",
            "CFBundlePackageType": "APPL",
            "LSUIElement": True,
        }
    )
)
subprocess.run(
    [
        "swiftc",
        str(sources / "DictationLifecycle.swift"),
        str(sources / "InterruptedDictations.swift"),
        str(path),
        "-o",
        str(exe),
    ],
    check=True,
)
result = subprocess.run([str(exe)], capture_output=True, text=True, timeout=20)
print(result.stdout, end="")
print(result.stderr, end="")
raise SystemExit(result.returncode)
