import AppKit
import ApplicationServices
import SwiftUI

@MainActor private final class RecoveryUIDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var previous: NSRunningApplication?
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard AXIsProcessTrusted() else {
            print("BLOCKED: synthetic UI fixture cannot inspect AX; no privacy permission changed")
            exit(2)
        }
        previous = NSWorkspace.shared.frontmostApplication
        let issue = RewriteRecoveryIssue(backend: .openai, reason: .invalidKey, paused: true)
        window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 540, height: 440),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "OpenVoiceFlow synthetic recovery QA"
        window.contentView = NSHostingView(rootView: RewriteRecoveryView(
            issue: issue, checking: false, modelOverride: "", onCheck: { _, _ in }, onDismiss: {}))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Task { await inspect() }
    }
    private func inspect() async {
        try? await Task.sleep(for: .milliseconds(400))
        let app = AXUIElementCreateApplication(getpid())
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { finish(2) }
        var labels: [String] = []
        var visited = 0
        var checkEnabled: Bool?
        func visit(_ element: AXUIElement) {
            visited += 1
            guard visited <= 400 else { return }
            for attribute in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute] {
                var value: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
                   let string = value as? String { labels.append(string) }
            }
            var role: CFTypeRef?
            var title: CFTypeRef?
            var description: CFTypeRef?
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXDescriptionAttribute as CFString, &description)
            AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value)
            if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
               role as? String == "AXButton" {
                AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &title)
                let buttonName = [title as? String, description as? String, value as? String]
                    .compactMap { $0 }.joined(separator: " | ")
                if buttonName.contains("Check & turn on AI cleanup") {
                    var enabled: CFTypeRef?
                    if AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &enabled) == .success {
                        checkEnabled = enabled as? Bool
                    }
                }
            }
            var children: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
               let children = children as? [AXUIElement] { children.forEach(visit) }
        }
        visit(raw as! AXUIElement)
        for text in ["API key rejected", "Enter or replace", "New API key", "Check & turn on AI cleanup",
                     "Continue with raw dictation", "may consume API credits", "Review results"] {
            guard labels.contains(where: { $0.contains(text) }) else {
                print("FAIL: recovery UI did not render expected actionable text: \(text)"); finish(1)
            }
        }
        guard !labels.contains(where: { $0.contains("private provider text") }) else { finish(1) }
        guard checkEnabled == false else {
            print("FAIL: rejected key can retry repeatedly without replacing it; AX enabled=\(String(describing: checkEnabled))"); finish(1)
        }
        let credits = RewriteRecoveryIssue(backend: .openai, reason: .insufficientCredits, paused: true)
        window.contentView = NSHostingView(rootView: RewriteRecoveryView(
            issue: credits, checking: false, modelOverride: "", onCheck: { _, _ in }, onDismiss: {}))
        try? await Task.sleep(for: .milliseconds(150))
        labels = []; visited = 0; checkEnabled = nil
        visit(raw as! AXUIElement)
        guard checkEnabled == true && labels.contains(where: { $0.contains("billing") }) &&
              labels.contains(where: { $0.contains("same key") }) else {
            print("FAIL: a user cannot recheck the same key after restoring credits"); finish(1)
        }
        let model = RewriteRecoveryIssue(backend: .openai, reason: .invalidModel, paused: true)
        window.contentView = NSHostingView(rootView: RewriteRecoveryView(
            issue: model, checking: false, modelOverride: "old-model", canCheck: false,
            onCheck: { _, _ in self.finish(1) }, onDismiss: {}))
        try? await Task.sleep(for: .milliseconds(150))
        labels = []; visited = 0; checkEnabled = nil
        visit(raw as! AXUIElement)
        guard checkEnabled == false && labels.contains(where: { $0.contains("Finish this dictation") }) else {
            print("FAIL: model recovery can interrupt a live dictation take"); finish(1)
        }
        print("PASS REAL-MAC: production recovery view renders cause, fix, key entry, bounded test disclosure and raw/Copy path")
        finish(0)
    }
    private func finish(_ code: Int32) -> Never {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() { previous?.activate(options: []) }
        window?.orderOut(nil)
        exit(code)
    }
}
@main struct RecoveryUIFixture {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = RecoveryUIDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
