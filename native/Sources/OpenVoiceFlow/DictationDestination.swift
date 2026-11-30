import AppKit
import ApplicationServices

struct DestinationApplication: Equatable {
    let bundleID: String?
    let processID: pid_t
}

/// Identity and capabilities only; never field values, titles or selected text.
struct DestinationFocus {
    let window: AXUIElement
    let field: AXUIElement
    let role: String
    let subrole: String?
    let editable: Bool
    let enabled: Bool

    var acceptsPaste: Bool {
        ["AXTextField", "AXTextArea"].contains(role)
            && subrole != "AXSecureTextField" && editable && enabled
    }
    func sameIdentity(as other: Self) -> Bool {
        CFEqual(window, other.window) && CFEqual(field, other.field)
    }
}

/// Injectable OS boundary. Production checks use AX with bounded messaging timeouts.
struct DestinationAccess {
    let frontmost: () -> DestinationApplication?
    let focused: (pid_t) -> DestinationFocus?

    static let live = DestinationAccess(frontmost: {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return DestinationApplication(bundleID: app.bundleIdentifier, processID: app.processIdentifier)
    }, focused: { pid in
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
            return value
        }
        guard let w = value(app, kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID(),
              let f = value(app, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        let window = w as! AXUIElement
        let field = f as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.1)
        var windowPID: pid_t = 0; var fieldPID: pid_t = 0
        guard AXUIElementGetPid(window, &windowPID) == .success, windowPID == pid,
              AXUIElementGetPid(field, &fieldPID) == .success, fieldPID == pid,
              let role = value(field, kAXRoleAttribute) as? String,
              let enabled = value(field, kAXEnabledAttribute) as? Bool else { return nil }
        var subroleValue: CFTypeRef?
        let subroleResult = AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subroleValue)
        guard subroleResult == .success || subroleResult == .attributeUnsupported || subroleResult == .noValue else { return nil }
        var editable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(field, kAXValueAttribute as CFString, &editable) == .success else { return nil }
        return DestinationFocus(window: window, field: field, role: role, subrole: subroleValue as? String,
            editable: editable.boolValue, enabled: enabled)
    })
}

/// App identity is captured on Fn-down. Field identity is acquired at accepted
/// start BEFORE audio, outside the event callback. This is NOT event-bound field
/// identity: a within-app focus change between Fn-down and start remains a race.
struct DictationDestination {
    let bundleID: String?
    let processID: pid_t
    let appName: String
    let clipboardVersion: Int
    private let focus: DestinationFocus?
    private let release: ReleaseCheck
    private enum ReleaseCheck { case unchecked, matched, failed }

    init(bundleID: String?, processID: pid_t, appName: String, clipboardVersion: Int) {
        self.init(bundleID: bundleID, processID: processID, appName: appName,
            clipboardVersion: clipboardVersion, focus: nil, release: .unchecked)
    }
    private init(bundleID: String?, processID: pid_t, appName: String, clipboardVersion: Int,
                 focus: DestinationFocus?, release: ReleaseCheck) {
        self.bundleID = bundleID; self.processID = processID; self.appName = appName
        self.clipboardVersion = clipboardVersion; self.focus = focus; self.release = release
    }
    private func replacing(focus: DestinationFocus?, release: ReleaseCheck) -> Self {
        Self(bundleID: bundleID, processID: processID, appName: appName,
            clipboardVersion: clipboardVersion, focus: focus, release: release)
    }
    static func captureEvent() -> Self {
        let app = NSWorkspace.shared.frontmostApplication
        return .init(bundleID: app?.bundleIdentifier, processID: app?.processIdentifier ?? -1,
            appName: app?.localizedName ?? "Unknown", clipboardVersion: NSPasteboard.general.changeCount)
    }
    func captureFocusedFieldAtStart(using access: DestinationAccess = .live) -> Self {
        guard release == .unchecked, focus == nil, matchesApplication(using: access),
              let current = access.focused(processID), current.acceptsPaste,
              matchesApplication(using: access) else { return replacing(focus: nil, release: .failed) }
        return replacing(focus: current, release: .unchecked)
    }
    /// A failed release is sticky, including retry: returning to the old field
    /// later must not resurrect a take already known to have lost its target.
    func validatedAtRelease(using access: DestinationAccess = .live) -> Self {
        guard release != .failed, sameFocusedField(using: access) else { return replacing(focus: focus, release: .failed) }
        return replacing(focus: focus, release: .matched)
    }
    func matchesApplication(using access: DestinationAccess = .live) -> Bool {
        processID > 0 && access.frontmost() == DestinationApplication(bundleID: bundleID, processID: processID)
    }
    func matchesFocusedField(using access: DestinationAccess = .live) -> Bool {
        release == .matched && sameFocusedField(using: access)
    }
    private func sameFocusedField(using access: DestinationAccess) -> Bool {
        guard let focus, focus.acceptsPaste, matchesApplication(using: access),
              let current = access.focused(processID), current.acceptsPaste,
              focus.sameIdentity(as: current) else { return false }
        return matchesApplication(using: access)
    }
}
