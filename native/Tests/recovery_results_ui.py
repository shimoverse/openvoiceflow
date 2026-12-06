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
s = (sources / "DashboardView.swift").read_text()
start = s.index("if !reviewResults.isEmpty")
opening = s.index("{", start)
depth = 0
end = opening
for end in range(opening, len(s)):
    if s[end] == "{":
        depth += 1
    elif s[end] == "}":
        depth -= 1
        if depth == 0:
            break
card = s[start : end + 1]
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
        _ = lifecycle.markCompleted(copied) // Auto-dispatched, not manually acknowledged.
    }
    func copyPending(_ item:DictationLifecycle.Pending) {}
    func dismissPending(_ id:UUID) {}
}
struct DashboardRecoveryProbe:View {
    @ObservedObject var controller:AppController
    var uncertain=false
    var body:some View {
        let reviewResults=controller.lifecycle.resultsNeedingReview(historyIsUncertain:uncertain)
        return VStack { __CARD__ }.padding(20)
    }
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
        var failures:[String]=[]
        window.contentView=NSHostingView(rootView:PendingResultsView(controller:controller))
        try? await Task.sleep(for:.milliseconds(250))
        let pending=strings()
        if !pending.contains(where:{$0.contains("Waiting for Copy")}) || !pending.contains(where:{$0.contains("Copied or paste dispatched")}) || pending.contains("Completed") {
            failures.append("production PendingResultsView suggests unverified insertion instead of explicit Copy/paste-dispatch state")
        }
        window.contentView=NSHostingView(rootView:DashboardRecoveryProbe(controller:controller))
        try? await Task.sleep(for:.milliseconds(250))
        let dashboard=strings()
        if dashboard.contains(where:{$0.contains("latest 10")}) { failures.append("production dashboard still claims latest-10 eviction") }
        if !dashboard.contains(where:{$0.contains("Waiting for Copy")}) || dashboard.contains(where:{$0.contains("Copied or paste dispatched")}) {
            failures.append("production Home did not keep only the waiting result visible")
        }
        window.contentView=NSHostingView(rootView:DashboardRecoveryProbe(controller:controller,uncertain:true))
        try? await Task.sleep(for:.milliseconds(250))
        let uncertainDashboard=strings()
        if !uncertainDashboard.contains(where:{$0.contains("Copied or paste dispatched")}) {
            print("Synthetic uncertain dashboard AX labels: \(uncertainDashboard)")
            failures.append("production Home hid a completed result while its history save was uncertain")
        }
        if !failures.isEmpty { failures.forEach { print("FAIL: \($0)") }; finish(1) }
        print("PASS REAL-MAC: Review results keeps completed takes; Home shows waiting or uncertain results without claiming insertion")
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
""".replace("__CARD__", card)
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
        str(sources / "PendingResultsView.swift"),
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
