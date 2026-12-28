import AppKit
import ApplicationServices
import Carbon.HIToolbox

// Run the production AX capability probe with simulated system calls. The
// fixture never reads a real window, text value or user preference.
private struct AXFixture {
    static var current = AXFixture()
    static let pid: pid_t = 99001
    static let window = AXUIElementCreateApplication(pid + 1)
    static let field = AXUIElementCreateApplication(pid + 2)
    static let otherWindow = AXUIElementCreateApplication(pid + 3)
    var role = "AXTextArea"
    var subrole: String?
    var enabled: Bool? = true
    var editable: Bool?
    var writable: Set<String> = []
    var focusResult = AXError.success
    var editableResult = AXError.attributeUnsupported
    var fieldPID = pid
    var secureInput = false
    var focusAfterWake: AXError?
    var changedWindow = false
    var focusReads = 0
    var appRoleReads = 0
    var probes: [String] = []
}

func AXIsProcessTrusted() -> Bool { true }
func IsSecureEventInputEnabled() -> Bool { AXFixture.current.secureInput }

func AXUIElementSetMessagingTimeout(_ element: AXUIElement, _ seconds: Float) -> AXError {
    precondition(seconds > 0 && seconds <= 0.1)
    return .success
}

func AXUIElementSetAttributeValue(_ element: AXUIElement, _ name: CFString, _ value: CFTypeRef) -> AXError {
    preconditionFailure("the focus probe cannot change an app's accessibility preferences")
}

func AXUIElementGetPid(_ element: AXUIElement, _ pid: UnsafeMutablePointer<pid_t>) -> AXError {
    pid.pointee = CFEqual(element, AXFixture.field) ? AXFixture.current.fieldPID : AXFixture.pid
    return .success
}

func AXUIElementCopyAttributeValue(_ element: AXUIElement, _ name: CFString,
                                   _ out: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
    let fixture = AXFixture.current
    switch name as String {
    case kAXFocusedWindowAttribute:
        out.pointee = fixture.changedWindow && fixture.focusReads > 0 ? AXFixture.otherWindow : AXFixture.window
    case kAXFocusedUIElementAttribute:
        AXFixture.current.focusReads += 1
        let result = fixture.appRoleReads > 0 ? fixture.focusAfterWake ?? fixture.focusResult : fixture.focusResult
        guard result == .success else { return result }
        out.pointee = AXFixture.field
    case kAXRoleAttribute:
        if CFEqual(element, AXFixture.field) {
            out.pointee = fixture.role as CFString
        } else {
            precondition(CFEqual(element, AXUIElementCreateApplication(AXFixture.pid)))
            AXFixture.current.appRoleReads += 1
            out.pointee = "AXApplication" as CFString
        }
    case kAXSubroleAttribute:
        guard let value = fixture.subrole else { return .attributeUnsupported }
        out.pointee = value as CFString
    case kAXEnabledAttribute:
        guard let value = fixture.enabled else { return .attributeUnsupported }
        out.pointee = value as NSNumber
    case "AXEditable":
        guard let value = fixture.editable else { return fixture.editableResult }
        out.pointee = value as NSNumber
    default: preconditionFailure("focus inspection must not read editor contents: \(name)")
    }
    return .success
}

func AXUIElementIsAttributeSettable(_ element: AXUIElement, _ name: CFString,
                                    _ out: UnsafeMutablePointer<DarwinBoolean>) -> AXError {
    precondition(CFEqual(element, AXFixture.field))
    AXFixture.current.probes.append(name as String)
    out.pointee = DarwinBoolean(AXFixture.current.writable.contains(name as String))
    return .success
}

@main struct EditorCapabilityContracts {
    static func main() {
        func inspect(_ fixture: AXFixture, waitForWake: () -> Void = {},
                     isFrontmost: () -> Bool = { true }) -> DestinationFocus? {
            AXFixture.current = fixture
            return DestinationAccess.focusedElement(pid: AXFixture.pid, waitForWake: waitForWake, isFrontmost: isFrontmost)
        }
        for role in ["AXTextArea", "AXTextField", "AXSearchField", "AXComboBox", "AXWebArea", "AXGroup"] {
            let explicit = inspect(.init(role: role, enabled: nil, editable: true))
            precondition(explicit?.acceptsPaste == true)
            let readOnly = inspect(.init(role: role, editable: false, writable: [kAXSelectedTextAttribute]))
            precondition(readOnly?.acceptsPaste == false && AXFixture.current.probes.isEmpty)
            precondition(inspect(.init(role: role, writable: [kAXSelectedTextAttribute]))?.acceptsPaste == true)
            let standard = ["AXTextField", "AXTextArea", "AXSearchField"].contains(role)
            precondition(inspect(.init(role: role, writable: [kAXValueAttribute]))?.acceptsPaste == standard,
                         "writable choice or group value alone is not evidence of editable text")
            precondition(inspect(.init(role: role, editableResult: .cannotComplete)) == nil)
            precondition(AXFixture.current.probes.isEmpty, "timeouts cannot fall through to a more permissive probe")
        }
        for unsafe in [AXFixture(role: "AXSecureTextField", editable: true),
                       AXFixture(subrole: "AXSecureTextField", editable: true),
                       AXFixture(enabled: false, editable: true), AXFixture(role: "AXButton", editable: true)] {
            precondition(inspect(unsafe)?.acceptsPaste == false && AXFixture.current.probes.isEmpty)
        }
        precondition(inspect(.init(role: "AXWebArea", editable: true, fieldPID: AXFixture.pid + 9)) == nil,
                     "do not assume a child process belongs to the target browser")
        precondition(inspect(.init(focusResult: .attributeUnsupported))?.windowOnly == true)
        precondition(inspect(.init(focusResult: .attributeUnsupported, secureInput: true)) == nil)
        for error in [AXError.cannotComplete, .apiDisabled, .invalidUIElement] {
            precondition(inspect(.init(focusResult: error)) == nil, "missing focus must never authorize blind paste")
            precondition(AXFixture.current.appRoleReads == 0 && AXFixture.current.focusReads == 1)
        }
        print("PASS: AX editing capabilities, secure input, disabled controls, foreign processes, unavailable focus")

        // A cold browser may expose no focused field until asked for the
        // application role. A single read-only wake can recover that editor.
        let cold = AXFixture(editable: true, focusResult: .noValue, focusAfterWake: .success)
        precondition(inspect(cold)?.acceptsPaste == true)
        precondition(AXFixture.current.appRoleReads == 1 && AXFixture.current.focusReads == 2)
        AXFixture.current = cold
        precondition(DestinationAccess.focusedElement(pid: AXFixture.pid, wakeIfNeeded: false) { true } == nil)
        precondition(AXFixture.current.appRoleReads == 0 && AXFixture.current.focusReads == 1,
                     "pre-dispatch checks cannot wake another editor")
        for result in [AXError.noValue, .cannotComplete, .attributeUnsupported] {
            precondition(inspect(.init(focusResult: .noValue, focusAfterWake: result)) == nil)
            precondition(AXFixture.current.appRoleReads == 1 && AXFixture.current.focusReads == 2,
                         "a failed wake must not turn into another retry or a window-only paste")
        }
        var front = true
        precondition(inspect(cold, waitForWake: { front = false }, isFrontmost: { front }) == nil)
        precondition(!front && AXFixture.current.focusReads == 1,
                     "do not probe a background app after a focus change")
        var moved = cold
        moved.changedWindow = true
        precondition(inspect(moved) == nil, "a wake must not accept a new browser window")

        for cursor in [true, false] {
            let app = DestinationApplication(bundleID: "test.browser", processID: AXFixture.pid)
            let field = inspect(.init(editable: true))!
            var captures = 0, rechecks = 0
            let access = DestinationAccess(frontmost: { app }, focused: { _ in captures += 1; return field },
                recheck: { _ in rechecks += 1; return field }, pasteAtCursor: { cursor })
            let target = DictationDestination(bundleID: app.bundleID, processID: app.processID,
                                              appName: "Browser", clipboardVersion: 1)
                .captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access)
            precondition(target.deliveryFailure(using: access, retry: false) == nil)
            precondition(captures == 1 && rechecks == (cursor ? 1 : 2),
                         "only the initial capture in each mode can wake an app")
        }
        print("PASS: cold editor wakes once with an app role read, rejects a changed app or window and repeated misses")
    }
}
