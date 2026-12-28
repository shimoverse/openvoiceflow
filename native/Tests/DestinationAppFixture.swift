import AppKit
import ApplicationServices

/// Standalone synthetic app only: no AppController, microphone, settings,
/// history, Keychain or network. Exercises production AX + Paster end-to-end.
@MainActor private final class DeliveryFixtureDelegate: NSObject, NSApplicationDelegate {
    var status: Int32 = 1
    private var window: NSWindow!
    private let first = NSTextField()
    private let second = NSTextField()
    private let secure = NSSecureTextField()
    private let richText = NSTextView()
    private var previousApplication: NSRunningApplication?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard AXIsProcessTrusted() else {
            print("BLOCKED: isolated fixture lacks Accessibility permission; no prompt or permission change requested")
            exit(2)
        }
        previousApplication = NSWorkspace.shared.frontmostApplication
        let menu = NSMenu()
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editItem.submenu = editMenu
        menu.addItem(editItem)
        NSApp.mainMenu = menu
        window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 560, height: 310),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "OpenVoiceFlow synthetic delivery QA"
        let richScroll = NSScrollView()
        richScroll.documentView = richText
        richScroll.hasVerticalScroller = false
        richScroll.heightAnchor.constraint(equalToConstant: 60).isActive = true
        let stack = NSStackView(views: [NSTextField(labelWithString: "Synthetic fixture — no microphone or user settings"), richScroll, first, second, secure])
        stack.orientation = .vertical; stack.spacing = 16; stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        window.contentView = stack
        for field in [first, second, secure] { field.widthAnchor.constraint(equalToConstant: 500).isActive = true }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Task { await runChecks() }
    }
    private func focus(_ field: NSResponder) async {
        window.makeFirstResponder(field)
        try? await Task.sleep(for: .milliseconds(80))
    }
    private func snapshotClipboard() -> [[String: Data]] {
        (NSPasteboard.general.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type.rawValue, $0) } })
        }
    }
    private func runChecks() async {
        defer {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
                previousApplication?.activate(options: [])
            }
            window?.orderOut(nil)
            exit(status)
        }
        for _ in 0..<20 where NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid() {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() else {
            print("BLOCKED: synthetic fixture did not become frontmost; no paste attempted"); status = 2; return
        }
        let clipboardBefore = snapshotClipboard()
        let live = DestinationAccess.live
        let verified = DestinationAccess(frontmost: live.frontmost, focused: live.focused, recheck: live.recheck,
                                         trusted: live.trusted, pasteAtCursor: { false })
        await focus(richText)
        let richTarget = DictationDestination.captureEvent().captureFocusedFieldAtStart(using: verified).validatedAtRelease(using: verified)
        guard richTarget.matchesFocusedField(using: verified) else {
            print("FAIL: focused editable NSTextView was classified as unverified"); return
        }
        let richStatus = await Paster.deliver("Synthetic rich editor paste.", allowClipboard: { true }, to: richTarget, isCurrent: { true }, access: verified)
        guard richStatus == .pasteDispatched, richText.string == "Synthetic rich editor paste.", snapshotClipboard() == clipboardBefore else {
            print("FAIL: rich editor did not receive a safe paste and restore clipboard; status=\(richStatus)"); return
        }
        print("PASS REAL-MAC: focused NSTextView receives verified paste")
        richText.isEditable = false
        await focus(richText)
        let readOnly = DictationDestination.captureEvent().captureFocusedFieldAtStart(using: verified).validatedAtRelease(using: verified)
        let beforeReadOnly = NSPasteboard.general.changeCount
        let blockedReadOnly = await Paster.deliver("MUST NOT PASTE", allowClipboard: { true }, to: readOnly, isCurrent: { true }, access: verified)
        guard blockedReadOnly == .unsafeField, richText.string == "Synthetic rich editor paste.",
              NSPasteboard.general.changeCount == beforeReadOnly else {
            print("FAIL: read-only NSTextView was treated as an editable target; status=\(blockedReadOnly)"); return
        }
        richText.isEditable = true
        print("PASS REAL-MAC: read-only NSTextView cannot receive automatic paste")
        await focus(first)
        let stable = DictationDestination.captureEvent().captureFocusedFieldAtStart(using: verified).validatedAtRelease(using: verified)
        guard stable.matchesFocusedField(using: verified) else {
            print("BLOCKED: real AX focused-field identity/editability unavailable; no paste attempted"); status = 2; return
        }
        let result = await Paster.deliver("Synthetic stable-field paste.", allowClipboard: { true }, to: stable, isCurrent: { true }, access: verified)
        for _ in 0..<20 where first.stringValue != "Synthetic stable-field paste." {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard result == .pasteDispatched, first.stringValue == "Synthetic stable-field paste.", second.stringValue.isEmpty else {
            print("FAIL: synthetic Cmd-V was not observed in the intended field; status=\(result), first=\(first.stringValue), second=\(second.stringValue)"); return
        }
        guard snapshotClipboard() == clipboardBefore else {
            print("FAIL/BLOCKED: clipboard changed during QA; newer contents were not overwritten"); return
        }
        print("PASS REAL-MAC: stable NSTextField received synthetic text; other field unchanged; clipboard restored")

        await focus(first)
        let start = DictationDestination.captureEvent().captureFocusedFieldAtStart(using: verified)
        await focus(second)
        let changedRelease = start.validatedAtRelease(using: verified)
        let before = NSPasteboard.general.changeCount
        let blockedRelease = await Paster.deliver("MUST NOT PASTE", allowClipboard: { true }, to: changedRelease, isCurrent: { true }, access: verified)
        guard blockedRelease == .targetChanged, second.stringValue.isEmpty, NSPasteboard.general.changeCount == before else {
            print("FAIL: release field switch was not blocked"); return
        }
        await focus(first)
        let stableRelease = DictationDestination.captureEvent().captureFocusedFieldAtStart(using: verified).validatedAtRelease(using: verified)
        await focus(second)
        let blockedFinal = await Paster.deliver("MUST NOT PASTE", allowClipboard: { true }, to: stableRelease, isCurrent: { true }, access: verified)
        guard blockedFinal == .targetChanged, second.stringValue.isEmpty, NSPasteboard.general.changeCount == before else {
            print("FAIL: final field switch was not blocked"); return
        }
        print("PASS REAL-MAC: same-app field switch at release and before final delivery blocked without clipboard mutation")

        await focus(secure)
        let secretTarget = DictationDestination.captureEvent().captureFocusedFieldAtStart(using: verified).validatedAtRelease(using: verified)
        let blockedSecure = await Paster.deliver("MUST NOT PASTE", allowClipboard: { true }, to: secretTarget, isCurrent: { true }, access: verified)
        guard blockedSecure == .unsafeField, secure.stringValue.isEmpty, NSPasteboard.general.changeCount == before else {
            print("FAIL: secure field was not blocked; status=\(blockedSecure)"); return
        }
        print("PASS REAL-MAC: empty NSSecureTextField rejected; no secure content read or entered")
        let cursor = DestinationAccess.live
        guard cursor.pasteAtCursor() else {
            print("BLOCKED: run the fixture in a clean preference domain"); status = 2; return
        }
        await focus(first)
        let cursorStart = DictationDestination.captureEvent().captureFocusedFieldAtStart(using: cursor)
        await focus(second)
        let cursorTarget = cursorStart.validatedAtRelease(using: cursor)
        let cursorStatus = await Paster.deliver("Synthetic cursor paste", allowClipboard: { true }, to: cursorTarget,
                                               isCurrent: { true }, access: cursor)
        guard cursorStatus == .pasteDispatched, second.stringValue == "Synthetic cursor paste",
              snapshotClipboard() == clipboardBefore else {
            print("FAIL: cursor delivery did not follow the current field or restore the clipboard"); return
        }
        for copy in [false, true] {
            await focus(second)
            let bound = DictationDestination.captureEvent().captureFocusedFieldAtStart(using: cursor)
                .validatedAtRelease(using: cursor)
            let originalVersion = NSPasteboard.general.changeCount
            await focus(first)
            let moved = await Paster.deliver("MUST NOT PASTE", allowClipboard: { copy }, to: bound,
                                             isCurrent: { true }, access: cursor)
            guard moved == .targetChanged, first.stringValue == "Synthetic stable-field paste.",
                  second.stringValue == "Synthetic cursor paste", NSPasteboard.general.changeCount == originalVersion else {
                print("FAIL: Current field followed a field switch after release"); return
            }
            await focus(secure)
            let secureCursor = DictationDestination.captureEvent().captureFocusedFieldAtStart(using: cursor)
                .validatedAtRelease(using: cursor)
            let secureStatus = await Paster.deliver("MUST NOT PASTE", allowClipboard: { copy }, to: secureCursor,
                                                   isCurrent: { true }, access: cursor)
            guard secureStatus == .unsafeField, secure.stringValue.isEmpty, NSPasteboard.general.changeCount == originalVersion else {
                print("FAIL: Current field accepted a synthetic secure field"); return
            }
        }
        print("PASS REAL-MAC: Current field follows focus until release and blocks changed and secure fields")
        status = 0
    }
}

@main struct DeliveryAppFixture {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = DeliveryFixtureDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
        exit(delegate.status)
    }
}
