import AppKit
import ApplicationServices
import Carbon.HIToolbox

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
    /// Some apps explicitly don't implement AXFocusedUIElement. A window
    /// can anchor a user-enabled paste but never authorize typing into it.
    var windowOnly = false

    var acceptsPaste: Bool {
        !windowOnly && ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField",
                        "AXGroup", "AXWebArea"].contains(role)
            && subrole != "AXSecureTextField" && editable && enabled != false
    }
    func sameIdentity(as other: Self) -> Bool {
        windowOnly == other.windowOnly && role == other.role && subrole == other.subrole
            && CFEqual(window, other.window) && CFEqual(field, other.field)
    }
}

/// Injectable boundary for app identity, permissions and field metadata.
struct DestinationAccess {
    let frontmost: () -> DestinationApplication?
    let focused: (pid_t) -> DestinationFocus?
    let recheck: (pid_t) -> DestinationFocus?
    let trusted: () -> Bool
    static let cursorPasteKey = "pasteAtCursor"
    static let cursorPasteDefault = true
    let pasteAtCursor: () -> Bool

    /// Read on the hotkey path even before the Settings view has been opened.
    /// A missing preference uses the new default. Preserve an explicit Off.
    static func cursorPasteEnabled(in defaults: UserDefaults) -> Bool {
        guard let value = defaults.object(forKey: cursorPasteKey) else { return cursorPasteDefault }
        return value as? Bool ?? false
    }

    init(frontmost: @escaping () -> DestinationApplication?, focused: @escaping (pid_t) -> DestinationFocus?,
         recheck: ((pid_t) -> DestinationFocus?)? = nil,
         trusted: @escaping () -> Bool = { true }, pasteAtCursor: @escaping () -> Bool) {
        self.frontmost = frontmost; self.focused = focused; self.trusted = trusted
        self.recheck = recheck ?? focused
        self.pasteAtCursor = pasteAtCursor
    }

    static let live = DestinationAccess(frontmost: {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return DestinationApplication(bundleID: app.bundleIdentifier, processID: app.processIdentifier)
    }, focused: { pid in
        focusedElement(pid: pid) { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
    }, recheck: { pid in
        focusedElement(pid: pid, wakeIfNeeded: false) { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
    }, trusted: { AXIsProcessTrusted() }, pasteAtCursor: {
        DestinationAccess.cursorPasteEnabled(in: .standard)
    })

    static func focusedElement(pid: pid_t, wakeIfNeeded: Bool = true,
                               waitForWake: () -> Void = { Thread.sleep(forTimeInterval: 0.035) },
                               isFrontmost: () -> Bool) -> DestinationFocus? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        guard AXUIElementSetMessagingTimeout(app, 0.1) == .success else { return nil }
        func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
            return value
        }
        guard let w = value(app, kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        let window = w as! AXUIElement
        var windowPID: pid_t = 0
        guard AXUIElementGetPid(window, &windowPID) == .success, windowPID == pid else { return nil }
        var focused: CFTypeRef?
        var result = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused)
        if result == .attributeUnsupported, !IsSecureEventInputEnabled() {
            return DestinationFocus(window: window, field: window, role: "AXWindow", subrole: nil,
                                    editable: false, enabled: nil, windowOnly: true)
        }
        // A cold browser may publish its accessibility tree only after
        // the app's role is queried. No mutation or preference change.
        // Allow one short wait at initial capture only, never at dispatch.
        if result == .noValue && wakeIfNeeded {
            let deadline = ProcessInfo.processInfo.systemUptime + 0.06
            guard isFrontmost(), AXUIElementSetMessagingTimeout(app, 0.01) == .success,
                  value(app, kAXRoleAttribute) as? String == kAXApplicationRole else { return nil }
            waitForWake()
            guard ProcessInfo.processInfo.systemUptime < deadline, AXIsProcessTrusted(), isFrontmost() else { return nil }
            result = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused)
            guard result == .success, let current = value(app, kAXFocusedWindowAttribute),
                  CFEqual(window, current), isFrontmost(), ProcessInfo.processInfo.systemUptime < deadline else { return nil }
        }
        // No current focus, a timeout or a denial cannot justify a window paste.
        guard result == .success, let f = focused, CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        let field = f as! AXUIElement
        guard AXUIElementSetMessagingTimeout(field, 0.1) == .success else { return nil }
        var fieldPID: pid_t = 0
        guard AXUIElementGetPid(field, &fieldPID) == .success, fieldPID == pid,
              let role = value(field, kAXRoleAttribute) as? String else { return nil }
        var subroleValue: CFTypeRef?
        let subroleResult = AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subroleValue)
        let subrole = subroleValue as? String
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
            return DestinationFocus(window: window, field: field, role: role, subrole: subrole,
                editable: false, enabled: nil)
        }
        guard (subroleResult == .success && subrole != nil) ||
                subroleResult == .attributeUnsupported || subroleResult == .noValue else { return nil }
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
        // A text editor can accept keyboard input without exposing its
        // entire value for replacement. Never fetch that value to decide.
        func writable(_ name: String) -> Bool? {
            var flag = DarwinBoolean(false)
            switch AXUIElementIsAttributeSettable(field, name as CFString, &flag) {
            case .success: return flag.boolValue
            case .attributeUnsupported, .noValue: return false
            default: return nil
            }
        }
        let editable: Bool
        var explicit: CFTypeRef?
        switch AXUIElementCopyAttributeValue(field, "AXEditable" as CFString, &explicit) {
        case .success:
            guard let flag = explicit as? Bool else { return nil }
            editable = flag
        case .attributeUnsupported, .noValue:
            // A writable AXValue on a combo box or custom control may be a
            // non-text choice. Require specific evidence of editable text.
            let standardText = ["AXTextArea", "AXTextField", "AXSearchField"].contains(role)
            guard let canSetValue = standardText ? writable(kAXValueAttribute) : false,
                  let canEdit = canSetValue ? true : writable(kAXSelectedTextAttribute) else { return nil }
            editable = canEdit
        default:
            return nil
        }
        return DestinationFocus(window: window, field: field, role: role, subrole: subrole,
            editable: editable, enabled: enabled)
    }
}

/// Capture the app on hotkey-down. Current field binds at release, Original
/// field binds before audio. Neither may follow a different field afterward.
struct DictationDestination {
    let bundleID: String?
    // Preserve original-field protection for existing installations. This
    // determines capture timing only, never input method or verification.
    private var bindsAtStart: Bool {
        switch bundleID {
        case "com.openai.codex", "com.hnc.Discord", "com.tinyspeck.slackmacgap",
             "com.anthropic.claudefordesktop", "com.brave.Browser", "com.google.Chrome",
             "com.google.Chrome.canary", "com.microsoft.edgemac": return true
        default: return false
        }
    }
    let processID: pid_t
    let appName: String
    let clipboardVersion: Int
    private let focus: DestinationFocus?
    private let release: ReleaseCheck
    private enum ReleaseCheck: Equatable {
        case unchecked, matched, cursorStarted, cursorReleased
        case failed(DestinationFailure), cursorFailed(DestinationFailure)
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
        if access.pasteAtCursor(), bundleID != "app.openvoiceflow", !bindsAtStart {
            if let failure = cursorFailure(using: access) {
                return replacing(focus: nil, release: .failed(failure))
            }
            return replacing(focus: nil, release: .cursorStarted)
        }
        let (current, failure) = inspect(using: access, matching: nil)
        guard let current else { return replacing(focus: nil, release: .failed(failure ?? .fieldUnverified)) }
        return replacing(focus: current, release: .unchecked)
    }
    // Current field still binds at release when possible. The start editor is
    // captured after audio begins, solely for a return after a missed release.
    func captureReturnField(using access: DestinationAccess = .live) -> Self {
        guard release == .cursorStarted, focus == nil else { return self }
        let (current, _) = inspect(using: access, matching: nil)
        return replacing(focus: current, release: .cursorStarted)
    }

    func validatedAtRelease(using access: DestinationAccess = .live) -> Self {
        if case .failed = release { return self }
        if case .cursorFailed = release { return self }
        if release == .cursorStarted || release == .cursorReleased {
            guard access.pasteAtCursor() else { return replacing(focus: nil, release: .failed(.targetChanged)) }
            if let failure = cursorFailure(using: access) {
                return replacing(focus: focus, release: .cursorFailed(failure))
            }
            let expected = release == .cursorReleased ? focus : nil
            let (current, failure) = inspect(using: access, matching: expected, retry: false, allowWindow: true)
            if let failure { return replacing(focus: focus, release: .cursorFailed(failure)) }
            return replacing(focus: current, release: .cursorReleased)
        }
        let (_, failure) = inspect(using: access, matching: focus)
        if let failure { return replacing(focus: focus, release: .failed(failure)) }
        return replacing(focus: focus, release: .matched)
    }

    // Only an already identified editor can participate in the bounded wait.
    // Normal delivery and manual retries still honor the original release result.
    func returnCandidate(using access: DestinationAccess) -> Self? {
        guard let focus, focus.acceptsPaste else { return nil }
        switch release {
        case .matched:
            return self
        case .failed(let failure) where failure != .accessibilityMissing:
            return replacing(focus: focus, release: .matched)
        case .cursorReleased, .cursorFailed(.targetChanged), .cursorFailed(.fieldUnverified), .cursorFailed(.unsafeField):
            return access.pasteAtCursor() ? replacing(focus: focus, release: .cursorReleased) : nil
        default:
            return nil
        }
    }
    func matchesApplication(using access: DestinationAccess = .live) -> Bool {
        processID > 0 && access.frontmost() == DestinationApplication(bundleID: bundleID, processID: processID)
    }
    func matchesFocusedField(using access: DestinationAccess = .live) -> Bool {
        focus?.windowOnly == false && deliveryFailure(using: access) == nil
    }
    func directInsertionFocus(using access: DestinationAccess, allowWindow: Bool = false) -> (DestinationFocus?, DestinationFailure?) {
        if let failure = deliveryFailure(using: access) { return (nil, failure) }
        if focus?.windowOnly == true && !allowWindow { return (nil, .fieldUnverified) }
        return (focus, nil)
    }
    func deliveryFailure(using access: DestinationAccess = .live, retry: Bool = true) -> DestinationFailure? {
        guard access.trusted() else { return .accessibilityMissing }
        if case .failed(let failure) = release { return failure }
        if case .cursorFailed(let failure) = release { return failure }
        if release == .cursorStarted { return .targetChanged }
        if release == .cursorReleased, let failure = cursorFailure(using: access) { return failure }
        guard release == .matched || release == .cursorReleased, let focus else { return .fieldUnverified }
        return inspect(using: access, matching: focus, retry: retry, allowWindow: focus.windowOnly).1
    }
    /// Called at start, release, and both sides of the temporary clipboard
    /// write. Never promote an ordinary take or retry to cursor mode later.
    private func cursorFailure(using access: DestinationAccess) -> DestinationFailure? {
        guard access.trusted() else { return .accessibilityMissing }
        guard access.pasteAtCursor(), matchesApplication(using: access) else { return .targetChanged }
        return nil
    }
    private func inspect(using access: DestinationAccess, matching expected: DestinationFocus?,
                         retry: Bool = true, allowWindow: Bool = false) -> (DestinationFocus?, DestinationFailure?) {
        guard access.trusted() else { return (nil, .accessibilityMissing) }
        guard matchesApplication(using: access) else { return (nil, .targetChanged) }
        // Allow brief transient lookup failures for an already bound field.
        // A busy Mac may resume late. Skip any remaining delay in that case,
        // but still check the original field before giving up.
        let finalRetry = ProcessInfo.processInfo.systemUptime + 0.08
        var current = expected == nil ? access.focused(processID) : access.recheck(processID)
        // The initial read owns its bounded wake. A second blind capture
        // could bless a different field after a timeout or window switch.
        let retries = retry && expected != nil ? 2 : 0
        for attempt in 0..<retries {
            guard current == nil else { break }
            guard access.trusted() else { return (nil, .accessibilityMissing) }
            guard matchesApplication(using: access) else { return (nil, .targetChanged) }
            let delay = attempt == 0 ? 0.04 : finalRetry - ProcessInfo.processInfo.systemUptime
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            guard access.trusted() else { return (nil, .accessibilityMissing) }
            guard matchesApplication(using: access) else { return (nil, .targetChanged) }
            current = access.recheck(processID)
        }
        guard access.trusted() else { return (nil, .accessibilityMissing) }
        guard matchesApplication(using: access) else { return (nil, .targetChanged) }
        guard let current else { return (nil, .fieldUnverified) }
        if current.windowOnly {
            guard allowWindow, current.role == "AXWindow", current.subrole == nil,
                  current.enabled != false, CFEqual(current.window, current.field) else { return (nil, .fieldUnverified) }
            guard expected == nil || expected?.sameIdentity(as: current) == true else { return (nil, .targetChanged) }
            return (current, nil)
        }
        guard current.role != "AXSecureTextField", current.subrole != "AXSecureTextField",
              current.editable, current.enabled != false else {
            return (nil, .unsafeField)
        }
        guard current.acceptsPaste else { return (nil, .fieldUnverified) }
        guard expected == nil || expected?.sameIdentity(as: current) == true else { return (nil, .targetChanged) }
        return (current, nil)
    }
}
