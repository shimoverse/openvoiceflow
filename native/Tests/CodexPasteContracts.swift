import AppKit
import ApplicationServices

/// Production delivery and a private macOS pasteboard. No global key events,
/// real editors, user clipboard, settings, dictation history or microphone.
@main struct CodexPasteContracts {
    @MainActor static func main() async {
        let app = DestinationApplication(bundleID: "com.openai.codex", processID: 7100)
        let window = AXUIElementCreateApplication(7101)
        let field = DestinationFocus(window: window, field: AXUIElementCreateApplication(7102),
            role: "AXTextArea", subrole: nil, editable: true, enabled: true)
        let verified = DestinationAccess(frontmost: { app }, focused: { _ in field }, pasteAtCursor: { false })
        let cursor = DestinationAccess(frontmost: { app }, focused: { _ in field }, pasteAtCursor: { true })
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = SystemDictationPasteboard(board)
        let original = "previous copy"
        board.clearContents()
        precondition(board.setString(original, forType: .string))
        func start(_ access: DestinationAccess) -> DictationDestination {
            DictationDestination(bundleID: app.bundleID, processID: app.processID,
                appName: "ChatGPT", clipboardVersion: board.changeCount)
                .captureFocusedFieldAtStart(using: access)
        }
        func target(_ access: DestinationAccess) -> DictationDestination {
            start(access).validatedAtRelease(using: access)
        }
        func read() -> String? { board.string(forType: .string) }

        // These readers never insert into a field. Every dispatch must stay
        // unconfirmed even when the offered text is read or retained.
        // A manager reading immediately must not trigger an early restore. A
        // second take arriving during the first paste must wait its turn.
        let one = "First dictation\n第二行 🎙️"
        var commands = 0
        var firstReader: Task<[String?], Never>?
        var second: Task<DeliveryStatus, Never>?
        let first = await Paster.deliver(one, allowClipboard: { true }, to: target(verified), isCurrent: { true },
            access: verified, clipboard: clipboard, sendCommandV: {
                commands += 1
                precondition(read() == one)
                firstReader = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(750))
                    let at750 = read()
                    try? await Task.sleep(for: .milliseconds(550))
                    return [at750, read()]
                }
                let next = target(verified)
                second = Task { @MainActor in
                    await Paster.deliver("two", allowClipboard: { true }, to: next, isCurrent: { true },
                        access: verified, clipboard: clipboard, sendCommandV: {
                            commands += 1
                            precondition(read() == "two")
                            return true
                        }, wait: {})
                }
                return true
            })
        let observed = await firstReader?.value
        let followUp = await second?.value
        guard first == .pasteUnconfirmed, observed == [one, one], followUp == .pasteUnconfirmed,
              commands == 2, read() == original else {
            print("FAIL: a 750 or 1300 ms Codex read raced restoration or the next dictation")
            exit(1)
        }
        print("PASS: verified editor, early manager read, delayed read, overlapping takes, one command each")

        // No early manager. A slow first read must still get the text even if
        // the operation is superseded after its single Cmd-V was dispatched.
        var reader: Task<String?, Never>?
        var cancelled: Task<DeliveryStatus, Never>?
        cancelled = Task { @MainActor in
            await Paster.deliver("delayed", allowClipboard: { true }, to: target(cursor), isCurrent: { !Task.isCancelled },
                access: cursor, clipboard: clipboard, sendCommandV: {
                    commands += 1
                    cancelled?.cancel()
                    reader = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1300))
                        return read()
                    }
                    return true
                })
        }
        let sent = await cancelled?.value
        let delayed = await reader?.value
        precondition(sent == .pasteUnconfirmed && delayed == "delayed" && commands == 3 && read() == original,
                     "cancellation must not expose the previous clipboard to a slow reader")
        print("PASS: delayed cursor paste survives cancellation and restores the original copy")

        var quit: Task<String?, Never>?
        let unread = await Paster.deliver("unread", allowClipboard: { true }, to: target(verified), isCurrent: { true },
            access: verified, clipboard: clipboard, sendCommandV: {
                commands += 1
                quit = Task { @MainActor in
                    await Paster.waitForPendingPaste()
                    return read()
                }
                return true
            })
        let atQuit = await quit?.value
        precondition(unread == .pasteUnconfirmed && commands == 4 && atQuit == original && read() == original,
                     "an unread temporary paste must surface recovery without retrying Cmd-V")
        let replaced = await Paster.deliver("overridden", allowClipboard: { true }, to: target(cursor), isCurrent: { true },
            access: cursor, clipboard: clipboard, sendCommandV: { commands += 1; return true }, wait: {
                board.clearContents()
                precondition(board.setString("newer copy", forType: .string))
            })
        precondition(replaced == .pasteUnconfirmed && commands == 5 && read() == "newer copy")
        var copies = 0
        let retained = await Paster.deliver("keep", allowClipboard: { true }, to: target(verified), isCurrent: { true },
            access: verified, clipboard: clipboard, keepOnClipboard: true, onCopy: { copies += 1 },
            sendCommandV: { commands += 1; return true }, wait: {})
        precondition(retained == .pasteUnconfirmed && commands == 6 && copies == 1 && read() == "keep")
        print("PASS: unread paste is recoverable, newer copy wins, opted-in copy remains available")

        var reads = 0
        let transient = DestinationAccess(frontmost: { app }, focused: { _ in
            reads += 1
            // Reproduce a busy Mac resuming after the normal retry interval.
            if reads == 2 { Thread.sleep(forTimeInterval: 0.09) }
            return reads <= 2 ? nil : field
        }, pasteAtCursor: { false })
        let released = start(verified).validatedAtRelease(using: transient)
        precondition(released.deliveryFailure(using: verified) == nil && reads == 3,
                     "temporary missing focus at release must recover on the original editor")
        reads = 0
        let changed = DestinationAccess(frontmost: { app }, focused: { _ in
            reads += 1
            return reads <= 2 ? nil : DestinationFocus(window: window,
                field: AXUIElementCreateApplication(7103), role: "AXTextArea",
                subrole: nil, editable: true, enabled: true)
        }, pasteAtCursor: { false })
        let rejected = start(verified).validatedAtRelease(using: changed)
        precondition(rejected.deliveryFailure(using: verified) == .targetChanged && reads == 3)
        reads = 0
        let beforeWrite = board.changeCount
        let late = DestinationAccess(frontmost: { app }, focused: { pid in
            board.changeCount == beforeWrite ? field : changed.focused(pid)
        }, pasteAtCursor: { false })
        let blocked = await Paster.deliver("must not paste", allowClipboard: { true }, to: target(verified), isCurrent: { true },
            access: late, clipboard: clipboard, sendCommandV: { preconditionFailure("field changed") })
        precondition(blocked == .fieldUnverified && reads == 1 && read() == "keep",
                     "the final guard must not wait for another field")
        let movedBefore = board.changeCount
        reads = 2
        let finalFocus = DestinationAccess(frontmost: { app }, focused: { pid in
            board.changeCount == movedBefore ? field : changed.focused(pid)
        }, pasteAtCursor: { false })
        let redirected = await Paster.deliver("must not paste", allowClipboard: { true }, to: target(verified),
            isCurrent: { true }, access: finalFocus, clipboard: clipboard,
            sendCommandV: { preconditionFailure("field changed") })
        precondition(redirected == .targetChanged && reads == 3 && read() == "keep")
        print("PASS: transient missing focus recovers only on the original field")
    }
}
