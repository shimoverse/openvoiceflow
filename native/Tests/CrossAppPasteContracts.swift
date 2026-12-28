import AppKit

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
        func destination(_ id: String?) -> (DictationDestination, DestinationAccess) {
            let app = DestinationApplication(bundleID: id, processID: 7100)
            let access = DestinationAccess(frontmost: { app }, focused: { _ in
                preconditionFailure("Current field should not query the editor")
            }, pasteAtCursor: { true })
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
            let (ready, _) = destination(id)
            let accepted = await Paster.deliver("one", allowClipboard: { true }, to: ready, isCurrent: { true },
                access: access, clipboard: clipboard, sendCommandV: {
                    commands += 1
                    return read() == "one"
                }, wait: {})
            precondition(accepted == .pasteDispatched && commands == 2 && read() == original)
        }
        print("PASS: unread temporary paste is unconfirmed across browsers, native and unknown apps")

        for id in ["com.google.Chrome", "com.brave.Browser", "com.hnc.Discord", "com.tinyspeck.slackmacgap"] {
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
        print("PASS: unsupported direct paste never writes to the clipboard or dispatches Command-V")


        for id in ["com.apple.Safari", "example.unknown"] {
            let (target, access) = destination(id)
            var slowReader: Task<String?, Never>?
            var commands = 0
            var sent = false
            let pending = Task { @MainActor in
                await Paster.deliver("slow editor", allowClipboard: { true }, to: target, isCurrent: { true },
                    access: access, clipboard: clipboard, onExtendedWait: {
                        precondition(commands == 1)
                        sent = true
                    }, sendCommandV: {
                        commands += 1
                        // An immediate manager read must not release a delayed editor's clipboard.
                        if id == "com.apple.Safari" { precondition(read() == "slow editor") }
                        slowReader = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(650))
                            precondition(sent)
                            return read()
                        }
                        // Cancellation after dispatch must not race the editor.
                        withUnsafeCurrentTask { $0?.cancel() }
                        return true
                    })
            }
            let status = await pending.value
            let text = await slowReader?.value
            precondition(status == .pasteDispatched && text == "slow editor" && commands == 1 && read() == original)
        }
        print("PASS: 650 ms readers receive the dictation once even after cancellation, previous copy restored")
    }
}
