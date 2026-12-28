import AppKit
import ApplicationServices

/// Real, private pasteboard with simulated readers. No keystrokes, system
/// clipboard, microphone, network, or user profile.
@main struct CrossAppPasteContracts {
    @MainActor static func main() async {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = SystemDictationPasteboard(board)
        let original = "previous copy"
        board.clearContents()
        precondition(board.setString(original, forType: .string))
        func read() -> String? { board.string(forType: .string) }
        let window = AXUIElementCreateApplication(7101)
        let field = AXUIElementCreateApplication(7102)
        var focused = DestinationFocus(window: window, field: field, role: "AXTextArea", subrole: nil,
                                       editable: true, enabled: true)
        func destination(_ id: String?, cursor: Bool = true) -> (DictationDestination, DestinationAccess) {
            let app = DestinationApplication(bundleID: id, processID: 7100)
            let access = DestinationAccess(frontmost: { app }, focused: { _ in focused }, pasteAtCursor: { cursor })
            let target = DictationDestination(bundleID: id, processID: app.processID,
                appName: "Fixture", clipboardVersion: board.changeCount)
                .captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access)
            return (target, access)
        }
        for id in ["com.apple.Safari", "org.mozilla.firefox", "com.apple.TextEdit", "example.unknown", nil] {
            var commands = 0
            let (ignored, access) = destination(id)
            let missed = await Paster.deliver("ignored", allowClipboard: { true }, to: ignored, isCurrent: { true },
                access: access, clipboard: clipboard, onWait: { delivered in
                    precondition(!delivered && commands == 1, "preserve History without claiming insertion")
                }, sendCommandV: { commands += 1; return true }, wait: {})
            precondition(missed == .pasteUnconfirmed && commands == 1 && read() == original)
            let (uninserted, _) = destination(id)
            let manager = await Paster.deliver("ignored", allowClipboard: { true }, to: uninserted, isCurrent: { true },
                access: access, clipboard: clipboard, sendCommandV: {
                    commands += 1
                    return read() == "ignored"
                }, wait: {})
            precondition(manager == .pasteUnconfirmed && commands == 2 && read() == original,
                         "a clipboard manager reading the text cannot confirm an edit")
            let (ready, _) = destination(id)
            let text = "one\nline 🧭"
            ClipboardEditor.text = ""
            let accepted = await Paster.deliver(text, allowClipboard: { true }, to: ready, isCurrent: { true },
                access: access, clipboard: clipboard, sendCommandV: {
                    commands += 1
                    ClipboardEditor.insert(read()!)
                    return true
                }, wait: {})
            precondition(accepted == .pasteDispatched && commands == 3 && read() == original && ClipboardEditor.text == text)
        }
        print("PASS: editor readback verifies multiline paste and rejects manager reads across browsers, native and unknown apps")

        for id in ["com.google.Chrome", "com.brave.Browser", "com.hnc.Discord", "com.tinyspeck.slackmacgap",
                   "com.apple.Safari", "org.mozilla.firefox", "example.unknown", nil] {
            let app = DestinationApplication(bundleID: id, processID: 7100)
            let noField = DestinationAccess(frontmost: { app }, focused: { _ in nil }, pasteAtCursor: { true })
            let priorVersion = board.changeCount
            let target = DictationDestination(bundleID: id, processID: app.processID,
                appName: "Fixture", clipboardVersion: priorVersion)
                .captureFocusedFieldAtStart(using: noField).validatedAtRelease(using: noField)
            for copy in [false, true] {
                let status = await Paster.deliver("no field", allowClipboard: { copy }, to: target,
                    isCurrent: { true }, access: noField, clipboard: clipboard,
                    postTextEvent: { _, _ in preconditionFailure("unbound text event") },
                    sendCommandV: { preconditionFailure("unbound paste") })
                precondition(status == .fieldUnverified && read() == original && board.changeCount == priorVersion)
            }
        }
        print("PASS: missing focus never writes to the clipboard or dispatches Command-V")

        for id in ["com.apple.Safari", "example.unknown"] {
            let (target, access) = destination(id)
            var slowReader: Task<String?, Never>?
            var commands = 0
            var sent = false
            ClipboardEditor.text = ""
            let pending = Task { @MainActor in
                await Paster.deliver("slow editor", allowClipboard: { true }, to: target, isCurrent: { true },
                    access: access, clipboard: clipboard, onExtendedWait: {
                        precondition(commands == 1)
                        sent = true
                    }, onWait: { delivered in
                        precondition(sent && !delivered)
                    }, sendCommandV: {
                        commands += 1
                        // An immediate manager read must not release a delayed editor's clipboard.
                        if id == "com.apple.Safari" { precondition(read() == "slow editor") }
                        slowReader = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(650))
                            precondition(sent)
                            let payload = read()!
                            ClipboardEditor.insert(payload)
                            return payload
                        }
                        // Cancellation after dispatch must not race the editor.
                        withUnsafeCurrentTask { $0?.cancel() }
                        return true
                    })
            }
            let status = await pending.value
            let text = await slowReader?.value
            precondition(status == .pasteDispatched && text == "slow editor" && ClipboardEditor.text == text &&
                         commands == 1 && read() == original)
        }
        print("PASS: 650 ms readers receive the dictation once even after cancellation, previous copy restored")

        for result in [AXError.attributeUnsupported, .noValue, .cannotComplete] {
            let (target, access) = destination("example.unknown")
            ClipboardEditor.selectionResult = result
            let version = board.changeCount
            var commands = 0
            let status = await Paster.deliver("unobservable", allowClipboard: { true }, to: target,
                isCurrent: { true }, access: access, clipboard: clipboard, sendCommandV: {
                    commands += 1
                    return read() == "unobservable"
                }, wait: {})
            if result == .cannotComplete {
                precondition(status == .fieldUnverified && commands == 0 && version == board.changeCount)
            } else {
                precondition(status == .pasteUnconfirmed && commands == 1 && read() == original)
            }
        }
        ClipboardEditor.selectionResult = .success
        print("PASS: unsupported selection can receive one unconfirmed paste, a timeout blocks clipboard mutation")

        // Browsers can expose an editable frame as the focused AXWebArea.
        // Moving between two such frames changes neither window nor PID.
        for cursor in [false, true] {
            focused = DestinationFocus(window: window, field: field, role: "AXWebArea", subrole: nil,
                                       editable: true, enabled: nil)
            let (frame, access) = destination("org.mozilla.firefox", cursor: cursor)
            focused = DestinationFocus(window: window, field: AXUIElementCreateApplication(7104), role: "AXWebArea",
                                       subrole: nil, editable: true, enabled: nil)
            let beforeMove = board.changeCount
            for copy in [false, true] {
                let moved = await Paster.deliver("wrong frame", allowClipboard: { copy }, to: frame,
                    isCurrent: { true }, access: access, clipboard: clipboard,
                    postTextEvent: { _, _ in preconditionFailure("frame changed after release") },
                    sendCommandV: { preconditionFailure("frame changed after release") })
                precondition(moved == .targetChanged && board.changeCount == beforeMove)
            }
        }
        print("PASS: a different focused web frame in the same window cannot receive delayed input")

        func windowOnly(_ w: AXUIElement) -> DestinationFocus {
            DestinationFocus(window: w, field: w, role: "AXWindow", subrole: nil,
                             editable: false, enabled: nil, windowOnly: true)
        }
        focused = windowOnly(window)
        let id = "test.\(UUID().uuidString)"
        for cursor in [false, true] {
            for copy in [false, true] {
                let version = board.changeCount
                let (target, access) = destination(id, cursor: cursor)
                var commands = 0
                let status = await Paster.deliver("custom", allowClipboard: { copy }, to: target,
                    isCurrent: { true }, access: access, clipboard: clipboard,
                    postTextEvent: { _, _ in preconditionFailure("window alone cannot receive direct input") },
                    sendCommandV: { commands += 1; return read() == "custom" }, wait: {})
                if copy && cursor {
                    precondition(status == .pasteUnconfirmed && commands == 1 && read() == original)
                } else {
                    precondition(status == .fieldUnverified && commands == 0 && version == board.changeCount)
                }
            }
        }
        let (bound, boundAccess) = destination(id)
        let version = board.changeCount
        let blocked = await Paster.deliver("private", allowClipboard: { true }, to: bound,
            isCurrent: { true }, access: boundAccess, clipboard: clipboard, allowWindowOnlyPaste: false,
            sendCommandV: { preconditionFailure("private take cannot use a window-only fallback") })
        precondition(blocked == .fieldUnverified && board.changeCount == version)
        focused = windowOnly(AXUIElementCreateApplication(7103))
        precondition(bound.deliveryFailure(using: boundAccess) == .targetChanged)
        focused = DestinationFocus(window: window, field: field, role: "AXTextField",
                                   subrole: "AXSecureTextField", editable: true, enabled: true)
        precondition(bound.deliveryFailure(using: boundAccess) == .unsafeField)
        print("PASS: window-only fallback requires non-private Current field, Copy on and the same window")
    }
}
