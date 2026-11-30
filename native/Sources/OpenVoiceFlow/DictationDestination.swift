import AppKit
import ApplicationServices

/// Captured before the event callback queues UI work. No AX IPC, page text,
/// title, selection or URL is read on the hotkey path.
struct DictationDestination {
    let bundleID: String?
    let processID: pid_t
    let appName: String
    let clipboardVersion: Int
    let window: AXUIElement?
    let field: AXUIElement?
    // Asynchronous AX enrichment cannot prove which field owned key-down.
    // Fail closed until a separately verified event-bound identity is available.
    let eventBoundField: Bool

    static func captureEvent() -> Self {
        let app = NSWorkspace.shared.frontmostApplication
        return .init(bundleID: app?.bundleIdentifier, processID: app?.processIdentifier ?? -1,
            appName: app?.localizedName ?? "Unknown", clipboardVersion: NSPasteboard.general.changeCount,
            window: nil, field: nil, eventBoundField: false)
    }
    func enriched() async -> Self {
        await Task.detached(priority: .userInitiated) {
            guard AXIsProcessTrusted(), self.matchesApplication() else { return self }
            let app = AXUIElementCreateApplication(self.processID)
            AXUIElementSetMessagingTimeout(app, 0.15)
            func element(_ attribute: CFString) -> AXUIElement? {
                var value: CFTypeRef?
                guard AXUIElementCopyAttributeValue(app, attribute, &value) == .success,
                      let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
                return (value as! AXUIElement)
            }
            let window = element(kAXFocusedWindowAttribute as CFString)
            let field = element(kAXFocusedUIElementAttribute as CFString)
            guard self.matchesApplication() else { return self }
            return Self(bundleID: self.bundleID, processID: self.processID, appName: self.appName,
                clipboardVersion: self.clipboardVersion, window: window, field: field, eventBoundField: false)
        }.value
    }
    func matchesApplication() -> Bool {
        let app = NSWorkspace.shared.frontmostApplication
        return processID > 0 && app?.processIdentifier == processID && app?.bundleIdentifier == bundleID
    }
    func matchesFocusedField() -> Bool {
        guard eventBoundField, AXIsProcessTrusted(), matchesApplication(), let window, let field else { return false }
        let app = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(app, 0.1)
        var w: CFTypeRef?; var f: CFTypeRef?; var role: CFTypeRef?; var subrole: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &w) == .success,
              AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &f) == .success,
              let w, let f, CFEqual(w, window), CFEqual(f, field) else { return false }
        AXUIElementCopyAttributeValue(field, kAXRoleAttribute as CFString, &role)
        AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole)
        var settable = DarwinBoolean(false)
        return ["AXTextField", "AXTextArea"].contains(role as? String ?? "") && subrole as? String != "AXSecureTextField"
            && AXUIElementIsAttributeSettable(field, kAXValueAttribute as CFString, &settable) == .success && settable.boolValue
    }
}
