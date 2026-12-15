import AppKit
import ApplicationServices

struct DestinationApplication: Equatable {
    let bundleID: String?
    let processID: pid_t
}

enum DestinationFailure: Equatable { case targetChanged, fieldUnverified, unsafeField, accessibilityMissing }

/// Identity and capabilities only; never field values, titles or selected text.
struct DestinationFocus {
    let window: AXUIElement
    let field: AXUIElement
    let role: String
    let subrole: String?
    let editable: Bool
    /// Some editable macOS text views omit AXEnabled entirely. An explicit
    /// `false` still blocks delivery; editability must be proven separately.
    let enabled: Bool?

    var acceptsPaste: Bool {
        ["AXTextField", "AXTextArea"].contains(role)
            && subrole != "AXSecureTextField" && editable && enabled != false
    }
    func sameIdentity(as other: Self) -> Bool {
        CFEqual(window, other.window) && CFEqual(field, other.field)
    }
}

/// Injectable OS boundary. Production checks use AX with bounded messaging timeouts.
struct DestinationAccess {
    let frontmost: () -> DestinationApplication?
    let focused: (pid_t) -> DestinationFocus?
    let trusted: () -> Bool
    static let cursorPasteKey = "pasteAtCursor"
    let pasteAtCursor: () -> Bool

    init(frontmost: @escaping () -> DestinationApplication?, focused: @escaping (pid_t) -> DestinationFocus?,
         trusted: @escaping () -> Bool = { true }, pasteAtCursor: @escaping () -> Bool = { false }) {
        self.frontmost = frontmost; self.focused = focused; self.trusted = trusted
        self.pasteAtCursor = pasteAtCursor
    }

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
              let role = value(field, kAXRoleAttribute) as? String else { return nil }
        var subroleValue: CFTypeRef?
        let subroleResult = AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subroleValue)
        let subrole = subroleValue as? String
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
            return DestinationFocus(window: window, field: field, role: role, subrole: subrole,
                editable: false, enabled: nil)
        }
        guard subroleResult == .success || subroleResult == .attributeUnsupported || subroleResult == .noValue else { return nil }
        var enabledValue: CFTypeRef?
        let enabledResult = AXUIElementCopyAttributeValue(field, kAXEnabledAttribute as CFString, &enabledValue)
        let enabled: Bool?
        switch enabledResult {
        case .success:
            guard let flag = enabledValue as? Bool else { return nil }
            enabled = flag
        case .attributeUnsupported, .noValue:
            enabled = nil
        default:
            return nil // A timeout/denial is not evidence that the field is enabled.
        }
        if enabled == false {
            return DestinationFocus(window: window, field: field, role: role, subrole: subrole,
                editable: false, enabled: false)
        }
        var editable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(field, kAXValueAttribute as CFString, &editable) == .success else { return nil }
        return DestinationFocus(window: window, field: field, role: role, subrole: subrole,
            editable: editable.boolValue, enabled: enabled)
    }, trusted: { AXIsProcessTrusted() }, pasteAtCursor: {
        UserDefaults.standard.bool(forKey: DestinationAccess.cursorPasteKey)
    })
}

/// App identity is captured on Fn-down. Field identity is acquired at accepted
/// start BEFORE audio, outside the event callback. This is NOT event-bound field
/// identity: a within-app focus change between Fn-down and start remains a race.
struct DictationDestination {
    let bundleID: String?
    var isCodex: Bool { bundleID == "com.openai.codex" }
    let processID: pid_t
    let appName: String
    let clipboardVersion: Int
    private let focus: DestinationFocus?
    private let release: ReleaseCheck
    private enum ReleaseCheck: Equatable {
        case unchecked, matched, cursorStarted, cursorReleased, failed(DestinationFailure)
    }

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
        guard release == .unchecked, focus == nil else { return self }
        // Cursor mode delegates field selection to the app's normal Paste
        // command. Never query field metadata or values in this mode.
        if access.pasteAtCursor(), bundleID != "app.openvoiceflow" {
            if let failure = cursorFailure(using: access) {
                return replacing(focus: nil, release: .failed(failure))
            }
            return replacing(focus: nil, release: .cursorStarted)
        }
        let (current, failure) = inspect(using: access, matching: nil)
        guard let current else { return replacing(focus: nil, release: .failed(failure ?? .fieldUnverified)) }
        return replacing(focus: current, release: .unchecked)
    }
    /// A failed release is sticky, including retry: returning to the old field
    /// later must not resurrect a take already known to have lost its target.
    func validatedAtRelease(using access: DestinationAccess = .live) -> Self {
        if case .failed = release { return self }
        if release == .cursorStarted {
            if let failure = cursorFailure(using: access) {
                return replacing(focus: nil, release: .failed(failure))
            }
            return replacing(focus: nil, release: .cursorReleased)
        }
        let (_, failure) = inspect(using: access, matching: focus)
        if let failure { return replacing(focus: focus, release: .failed(failure)) }
        return replacing(focus: focus, release: .matched)
    }
    func matchesApplication(using access: DestinationAccess = .live) -> Bool {
        processID > 0 && access.frontmost() == DestinationApplication(bundleID: bundleID, processID: processID)
    }
    func matchesFocusedField(using access: DestinationAccess = .live) -> Bool {
        deliveryFailure(using: access) == nil
    }
    func deliveryFailure(using access: DestinationAccess = .live) -> DestinationFailure? {
        guard access.trusted() else { return .accessibilityMissing }
        if case .failed(let failure) = release { return failure }
        if release == .cursorReleased { return cursorFailure(using: access) }
        if release == .cursorStarted { return .targetChanged }
        guard release == .matched, let focus else { return .fieldUnverified }
        return inspect(using: access, matching: focus).1
    }
    /// Called at start, release, and both sides of the temporary clipboard
    /// write. Never promote an ordinary take or retry to cursor mode later.
    private func cursorFailure(using access: DestinationAccess) -> DestinationFailure? {
        guard access.trusted() else { return .accessibilityMissing }
        guard access.pasteAtCursor(), matchesApplication(using: access) else { return .targetChanged }
        return nil
    }
    private func inspect(using access: DestinationAccess, matching expected: DestinationFocus?) -> (DestinationFocus?, DestinationFailure?) {
        guard access.trusted() else { return (nil, .accessibilityMissing) }
        guard matchesApplication(using: access) else { return (nil, .targetChanged) }
        // Allow one extra Codex lookup only for a previously verified field.
        // A busy Mac may resume late. Skip any remaining delay in that case,
        // but still check the original field before giving up.
        let finalRetry = ProcessInfo.processInfo.systemUptime + 0.08
        var current = access.focused(processID)
        let retries = isCodex && expected != nil ? 2 : 1
        for attempt in 0..<retries {
            guard current == nil else { break }
            guard access.trusted() else { return (nil, .accessibilityMissing) }
            guard matchesApplication(using: access) else { return (nil, .targetChanged) }
            let delay = attempt == 0 ? 0.04 : finalRetry - ProcessInfo.processInfo.systemUptime
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            guard access.trusted() else { return (nil, .accessibilityMissing) }
            guard matchesApplication(using: access) else { return (nil, .targetChanged) }
            current = access.focused(processID)
        }
        guard access.trusted() else { return (nil, .accessibilityMissing) }
        guard matchesApplication(using: access) else { return (nil, .targetChanged) }
        guard let current else { return (nil, .fieldUnverified) }
        guard current.role != "AXSecureTextField", current.subrole != "AXSecureTextField",
              current.editable, current.enabled != false else {
            return (nil, .unsafeField)
        }
        guard current.acceptsPaste else { return (nil, .fieldUnverified) }
        guard expected == nil || expected?.sameIdentity(as: current) == true else { return (nil, .targetChanged) }
        return (current, nil)
    }
}
