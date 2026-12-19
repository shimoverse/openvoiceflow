#!/usr/bin/env python3
"""Render the exact production cleanup card with in-memory controller state.

No production AppController/store, app settings, key lookup, audio or network.
This is an opt-in real-Mac UI check, not a headless CI test.
"""

# Embedded Swift fixtures preserve their source formatting; Python line length does not apply.
# ruff: noqa: E501

import plistlib
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "native/Sources/OpenVoiceFlow"
scratch = ROOT / ".build/context-followup/settings-ui"
scratch.mkdir(parents=True, exist_ok=True)
text = (SOURCE / "DashboardView.swift").read_text()


def member(signature):
    start = text.index(signature)
    brace = text.index("{", start)
    depth = 0
    for end in range(brace, len(text)):
        if text[end] == "{":
            depth += 1
        elif text[end] == "}":
            depth -= 1
            if depth == 0:
                return text[start : end + 1]
    raise AssertionError("Unbalanced production member")


members = "\n".join(
    member(s)
    for s in [
        "@ViewBuilder private var cleanupCard:",
        "private func settingsHint(",
        "private var configuredRewriteBackend:",
        "private func submitCloudKey(",
        "private func submitCloudModel(",
        "private func providerLabel(",
        "private var backendBinding:",
        "private var cloudModelBinding:",
        "private func bind<V>",
    ]
)
providers = next(line.strip() for line in text.splitlines() if "static let cleanupProviders:" in line)
assert "controller.provideCloudKey(" in members and "controller.beginCloudKeyEdit(" in members, (
    "Settings must validate a completed key instead of only storing every keystroke"
)
assert "!controller.isRecording && !controller.isWorking" in member(
    "private func submitCloudModel("
), "model submission must not discard an active take"
assert members.count(".disabled(controller.isRecording || controller.isWorking)") >= 2, (
    "key and model inputs must be unavailable during active dictation"
)
assert "!controller.isRecording && !controller.isWorking" in member(
    "private func submitCloudKey("
), "key submission must not mark an unattempted draft as checked during recording"
fixture = r"""
import AppKit
import SwiftUI
import ApplicationServices

@MainActor final class FixtureController: ObservableObject {
    @Published var settings: Settings
    @Published var cloudChecking = false
    @Published var isRecording = false
    @Published var isWorking = false
    @Published var cloudStatusMessage: String?
    var validationCalls = 0
    init() { var value = Settings(); value.backend = .onDevice; settings = value }
    func chooseBackend(_ backend: Backend) { settings.backend = backend }
    func setRewriteMode(_ mode: RewriteMode, for id: String?) {}
    func beginCloudKeyEdit(for backend: Backend) { settings.backend = .none; settings.pausedCloudBackend = backend }
    func provideCloudKey(_ key: String, for backend: Backend, modelOverride: String? = nil) { validationCalls += 1 }
    func provideCloudModel(_ model: String, for backend: Backend) { validationCalls += 1 }
}
struct FixtureCounters {
    enum Event { case cleanupBackendChanged }
    func record(_ event: Event) {}
}
struct SettingsProbe: View {
    @ObservedObject var controller: FixtureController
    @State private var apiKeyDraft = ""
    @State private var loadedAPIKey = ""
    @State private var cloudModelDraft = ""
    @FocusState private var apiKeyFocused: Bool
    let usageCounters = FixtureCounters()
    let dark = false
    enum DT { static let destructive = Color.red, warnAmber = Color.orange }
    var ink2: Color { .secondary }
    __PROVIDERS__
    var body: some View { cleanupCard.padding(20).frame(width: 650) }
    func reloadAPIKeyDraft() {} // Never query the user's Keychain.
    func settingsCard<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) { Text(title); content() }
    }
    func settingsRow<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        HStack { Text(title); Spacer(); content() }
    }
    __MEMBERS__
}
@MainActor final class FixtureDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let controller = FixtureController()
    var previous: NSRunningApplication?
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard AXIsProcessTrusted() else { print("BLOCKED: settings fixture AX permission unavailable; no permission change requested"); exit(2) }
        previous = NSWorkspace.shared.frontmostApplication
        window = NSWindow(contentRect: NSRect(x: 140, y: 140, width: 700, height: 480), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "OpenVoiceFlow synthetic settings QA"
        window.contentView = NSHostingView(rootView: SettingsProbe(controller: controller))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            let app = AXUIElementCreateApplication(getpid())
            var raw: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &raw) == .success,
                let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { print("BLOCKED: fixture window unavailable"); finish(2) }
            var popupCount = 0
            var visited = 0
            func visit(_ element: AXUIElement) {
                visited += 1
                guard visited < 2000 else { return }
                var role: CFTypeRef?
                AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
                if role as? String == "AXPopUpButton" { popupCount += 1 }
                var children: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
                    let children = children as? [AXUIElement] { children.forEach(visit) }
            }
            visit(raw as! AXUIElement)
            // One provider + one default-mode picker; per-app disclosure is closed.
            guard popupCount == 2 else { print("FAIL: rendered cleanup card has \(popupCount) popup pickers; expected exactly provider + mode (2)"); finish(1) }
            controller.settings.backend = .none
            controller.settings.pausedCloudBackend = .openai
            try? await Task.sleep(for: .milliseconds(250))
            var labels: [String] = []
            var count = 0
            func collect(_ element: AXUIElement) {
                count += 1
                guard count <= 2000 else { return }
                for attr in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute] {
                    var value: CFTypeRef?
                    if AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success,
                       let string = value as? String { labels.append(string) }
                }
                var children: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
                   let children = children as? [AXUIElement] { children.forEach(collect) }
            }
            collect(raw as! AXUIElement)
            for expected in ["Paste your key", "Check & enable", "AI cleanup is off", "may consume API credits"] {
                guard labels.contains(where: { $0.contains(expected) }) else {
                    print("FAIL: paused provider has no actionable key check: \(expected)"); finish(1)
                }
            }
            controller.settings.pausedCloudReason = "insufficientCredits"
            try? await Task.sleep(for: .milliseconds(150))
            labels = []; count = 0
            collect(raw as! AXUIElement)
            guard labels.contains(where: { $0.contains("API credits unavailable") }) &&
                  labels.contains(where: { $0.contains("billing") }) else {
                print("FAIL: restarting with paused cleanup hides the saved credit problem and fix"); finish(1)
            }
            print("PASS REAL-MAC: production cleanup card renders one provider/mode picker and an actionable paused cloud setup")
            finish(0)
        }
    }
    func finish(_ code: Int32) -> Never {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() { previous?.activate(options: []) }
        window?.orderOut(nil)
        exit(code)
    }
}
@main struct SettingsUIFixture {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = FixtureDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
""".replace("__PROVIDERS__", providers).replace("__MEMBERS__", members)
path = scratch / "SettingsUIFixture.swift"
path.write_text(fixture)
app = scratch / "SettingsUIFixture.app"
executable = app / "Contents/MacOS/SettingsUIFixture"
executable.parent.mkdir(parents=True, exist_ok=True)
(app / "Contents/Info.plist").write_bytes(
    plistlib.dumps(
        {
            "CFBundleIdentifier": "app.openvoiceflow.qa.settingsfixture",
            "CFBundleExecutable": "SettingsUIFixture",
            "CFBundlePackageType": "APPL",
            "LSUIElement": True,
        }
    )
)
files = [
    SOURCE / (name + ".swift")
    for name in (
        "Settings",
        "HotkeyEngine",
        "CleanupProvider",
        "RewriteRouting",
        "CloudRewriteGate",
        "NativeRewrite",
        "DictationDestination",
        "DictationCapture",
    )
]
subprocess.run(["swiftc", *map(str, files), str(path), "-o", str(executable)], check=True)
result = subprocess.run([str(executable)], capture_output=True, text=True, timeout=20)
print(result.stdout, end="")
print(result.stderr, end="")
raise SystemExit(result.returncode)
