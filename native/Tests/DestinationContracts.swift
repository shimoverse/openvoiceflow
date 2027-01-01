import AppKit
import ApplicationServices

private final class SyntheticClipboard: DictationPasteboard {
    var changeCount = 9
    var text = "user clipboard"
    var writes = 0
    var failWrite = false
    var onSnapshot: (() -> Void)?
    func snapshot() -> [[NSPasteboard.PasteboardType: Data]]? {
        let saved = [[NSPasteboard.PasteboardType.string: Data(text.utf8)]]
        onSnapshot?()
        return saved
    }
    func replace(with text: String) -> PasteboardWriteResult { self.text = failWrite ? "" : text; writes += 1; changeCount += 1; return .init(written: !failWrite, ownership: changeCount) }
    func restore(_ saved: [[NSPasteboard.PasteboardType: Data]]) {
        text = saved.first?[.string].map { String(decoding: $0, as: UTF8.self) } ?? ""
        changeCount += 1
    }
}

@main struct DestinationContracts {
    @MainActor static func main() async {
        let app = DestinationApplication(bundleID: "com.todesktop.230313mzl4w4u92", processID: 7000)
        let window = AXUIElementCreateApplication(7001)
        let firstField = AXUIElementCreateApplication(7002)
        let secondField = AXUIElementCreateApplication(7003)
        var front: DestinationApplication? = app
        var focused: DestinationFocus? = DestinationFocus(window: window, field: firstField,
            role: "AXTextField", subrole: nil, editable: true, enabled: true)
        var queries = 0
        let access = DestinationAccess(frontmost: { front }, focused: { _ in queries += 1; return focused }, pasteAtCursor: { false })
        func event() -> DictationDestination {
            DictationDestination(bundleID: app.bundleID, processID: app.processID, appName: "Synthetic", clipboardVersion: 9)
        }
        var dispatches = 0
        let clipboard = SyntheticClipboard()
        func deliver(_ target: DictationDestination) async -> DeliveryStatus {
            await Paster.deliver("synthetic dictation", allowClipboard: { true }, to: target, isCurrent: { true }, access: access,
                clipboard: clipboard, sendCommandV: {
                    dispatches += 1
                    ClipboardEditor.insert(clipboard.text)
                    return true
                }, wait: {})
        }
        // First launch and upgrades without a saved choice must use the same
        // path before the dashboard opens. Never touch the user's preferences.
        let suite = "app.openvoiceflow.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = DestinationAccess.cursorPasteKey
        precondition(defaults.object(forKey: key) == nil)
        var permitted = true
        var cursorQueries = 0
        let cursor = DestinationAccess(frontmost: { front }, focused: { _ in
            cursorQueries += 1
            return focused
        }, trusted: { permitted }, pasteAtCursor: { DestinationAccess.cursorPasteEnabled(in: defaults) })
        let startCursor = event().captureFocusedFieldAtStart(using: cursor)
        precondition(startCursor.deliveryFailure(using: cursor) != nil, "cursor mode still requires release")
        precondition(cursorQueries == 0, "Current field must not delay the start of audio")
        let ready = startCursor.validatedAtRelease(using: cursor)
        precondition(cursorQueries == 1, "bind the current editor once at release")
        var cursorDispatches = 0
        func pasteAtCursor(_ target: DictationDestination, _ board: SyntheticClipboard) async -> DeliveryStatus {
            var sent = false, saved = false
            return await Paster.deliver("cursor sample", allowClipboard: { true }, to: target, isCurrent: { true }, access: cursor,
                clipboard: board, onWait: { delivered in
                    precondition(!delivered && sent && !saved, "post before History I/O but wait for editor acknowledgement")
                    saved = true
                }, sendCommandV: {
                    precondition(board.text == "cursor sample")
                    cursorDispatches += 1
                    sent = true
                    ClipboardEditor.insert(board.text)
                    return true
                }, wait: { precondition(saved, "History should not wait for clipboard restoration") })
        }
        let original = SyntheticClipboard()
        let cursorResult = await pasteAtCursor(ready, original)
        precondition(cursorResult == .pasteDispatched && original.text == "user clipboard" &&
                     cursorDispatches == 1 && ClipboardEditor.text == "cursor sample")
        let first = focused
        focused = DestinationFocus(window: window, field: secondField, role: "AXTextArea", subrole: nil,
                                   editable: true, enabled: true)
        precondition(startCursor.validatedAtRelease(using: cursor).deliveryFailure(using: cursor) == nil,
                     "Current field may follow a move before release")
        for target in [ready, ready.validatedAtRelease(using: cursor)] {
            let untouched = SyntheticClipboard()
            let blocked = await pasteAtCursor(target, untouched)
            precondition(blocked == .targetChanged && untouched.writes == 0 && cursorDispatches == 1,
                         "a delayed result or retry cannot follow focus after release")
        }
        focused = first
        let changed = SyntheticClipboard()
        changed.onSnapshot = { front = .init(bundleID: app.bundleID, processID: 7009) }
        let changedResult = await pasteAtCursor(ready, changed)
        precondition(changedResult == .targetChanged && changed.text == "user clipboard")
        let rejected = startCursor.validatedAtRelease(using: cursor)
        front = app
        precondition(rejected.deliveryFailure(using: cursor) == .targetChanged)
        defaults.set(false, forKey: key)
        precondition(ready.deliveryFailure(using: cursor) == .targetChanged)
        let strict = DestinationAccess(frontmost: { front }, focused: { _ in nil },
                                       pasteAtCursor: cursor.pasteAtCursor)
        let unverified = event().captureFocusedFieldAtStart(using: strict).validatedAtRelease(using: strict)
        precondition(unverified.deliveryFailure(using: strict) == .fieldUnverified)
        defaults.set(true, forKey: key)
        precondition(ready.deliveryFailure(using: cursor) == nil)
        precondition(unverified.deliveryFailure(using: cursor) == .fieldUnverified,
                     "changing the preference must not redirect a previously rejected take")
        defaults.removeObject(forKey: key)
        permitted = false
        precondition(ready.deliveryFailure(using: cursor) == .accessibilityMissing)
        permitted = true
        let newerBoard = SyntheticClipboard()
        newerBoard.changeCount += 1
        let newerResult = await pasteAtCursor(ready, newerBoard)
        precondition(newerResult == .copyAvailable && newerBoard.writes == 0 && cursorDispatches == 1)
        let failedBoard = SyntheticClipboard()
        let failedSend = await Paster.deliver("sample", allowClipboard: { true }, to: ready, isCurrent: { true }, access: cursor,
            clipboard: failedBoard, onCopy: { preconditionFailure("Copy is off") },
            sendCommandV: { false }, wait: { preconditionFailure("nothing sent") })
        precondition(failedSend == .copyAvailable && failedBoard.text == "user clipboard")
        let ownApp = DestinationApplication(bundleID: "app.openvoiceflow", processID: 7111)
        let ownAccess = DestinationAccess(frontmost: { ownApp }, focused: { _ in nil },
                                          pasteAtCursor: cursor.pasteAtCursor)
        let onboarding = DictationDestination(bundleID: ownApp.bundleID, processID: ownApp.processID,
            appName: "OpenVoiceFlow", clipboardVersion: 9)
            .captureFocusedFieldAtStart(using: ownAccess).validatedAtRelease(using: ownAccess)
        precondition(onboarding.deliveryFailure(using: ownAccess) == .fieldUnverified)
        print("PASS: Current field binds at release, respects opt-out, app identity, permissions and clipboard ownership")
        // ChatGPT may not read the temporary clipboard until well after the key event.
        let chat = DestinationApplication(bundleID: "com.openai.codex", processID: 7100)
        let chatAccess = DestinationAccess(frontmost: { chat }, focused: { _ in focused }, pasteAtCursor: { true })
        func chatTarget(_ version: Int) -> DictationDestination {
            DictationDestination(bundleID: chat.bundleID, processID: chat.processID,
                appName: "ChatGPT", clipboardVersion: version)
                .captureFocusedFieldAtStart(using: chatAccess).validatedAtRelease(using: chatAccess)
        }
        let slow = SyntheticClipboard()
        var delayedRead: Task<String, Never>?
        var commands = 0
        let firstPaste = await Paster.deliver("first dictation", allowClipboard: { true }, to: chatTarget(slow.changeCount),
            isCurrent: { true }, access: chatAccess, clipboard: slow, sendCommandV: {
                commands += 1
                delayedRead = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(375))
                    return slow.text
                }
                return true
            })
        let received = await delayedRead?.value
        guard received == "first dictation" else {
            print("FAIL: delayed reader received the previous clipboard instead of the first dictation")
            exit(1)
        }
        precondition(firstPaste == .pasteUnconfirmed && commands == 1 && slow.text == "user clipboard",
                     "reading the pasteboard alone is not insertion")
        print("PASS: delayed first paste, exactly one command and original clipboard restored")

        // Exercise the actual macOS pasteboard implementation on a private board.
        // No user clipboard, fields, microphone, windows or key events.
        let isolated = NSPasteboard.withUniqueName()
        defer { isolated.releaseGlobally() }
        let pasteboard = SystemDictationPasteboard(isolated)
        isolated.clearContents()
        isolated.setString("previous", forType: .string)
        var next: DictationDestination?
        var followUp: Task<DeliveryStatus, Never>?
        var queued = false
        let prior = await Paster.deliver("one", allowClipboard: { true }, to: chatTarget(isolated.changeCount), isCurrent: { true },
            access: chatAccess, clipboard: pasteboard, sendCommandV: {
                precondition(isolated.string(forType: .string) == "one")
                return true
            }, wait: {
                let second = chatTarget(isolated.changeCount)
                followUp = Task { @MainActor in
                    await Paster.deliver("two", allowClipboard: { true }, to: second, isCurrent: { true },
                        access: chatAccess, clipboard: pasteboard, onWait: { delivered in
                            precondition(!delivered, "queued and unread pastes must stay pending")
                            queued = true
                        }, sendCommandV: {
                            precondition(isolated.string(forType: .string) == "two")
                            return true
                        }, wait: { next = chatTarget(isolated.changeCount) })
                }
                for _ in 0..<100 where !queued { try? await Task.sleep(for: .milliseconds(5)) }
                precondition(queued, "a second finished take must reach History before the first restore")
                precondition(isolated.string(forType: .string) == "one")
            })
        let secondStatus = await followUp?.value
        precondition(prior == .pasteUnconfirmed && secondStatus == .pasteUnconfirmed)
        precondition(isolated.string(forType: .string) == "previous")
        isolated.clearContents()
        isolated.setString("newer copy", forType: .string)
        let superseded = await Paster.deliver("three", allowClipboard: { true }, to: next!, isCurrent: { true },
            access: chatAccess, clipboard: pasteboard,
            sendCommandV: { preconditionFailure("newer user copy must win") }, wait: {})
        precondition(superseded == .copyAvailable && isolated.string(forType: .string) == "newer copy")
        print("PASS: overlapping takes survive our own restore, never a newer clipboard change")

        var transientReads = 0
        let flaky = DestinationAccess(frontmost: { front }, focused: { _ in
            transientReads += 1
            return transientReads == 1 ? nil : focused
        }, pasteAtCursor: { false })
        let missed = event().captureFocusedFieldAtStart(using: flaky).validatedAtRelease(using: flaky)
        precondition(missed.deliveryFailure(using: access) == .fieldUnverified && transientReads == 1,
                     "a failed initial capture cannot bind to a new field that appeared later")
        var releaseReads = 0
        let flakyRelease = DestinationAccess(frontmost: { front }, focused: { _ in
            releaseReads += 1
            return releaseReads == 1 ? nil : focused
        }, pasteAtCursor: { false })
        let releasedAfterRetry = event().captureFocusedFieldAtStart(using: access).validatedAtRelease(using: flakyRelease)
        precondition(releasedAfterRetry.matchesFocusedField(using: access) && releaseReads >= 2,
            "transient AX focus loss at release must recover only when the original field remains focused")
        var finalReads = 0
        let flakyFinal = DestinationAccess(frontmost: { front }, focused: { _ in
            finalReads += 1
            return finalReads == 1 ? nil : focused
        }, pasteAtCursor: { false })
        precondition(releasedAfterRetry.matchesFocusedField(using: flakyFinal) && finalReads >= 2,
            "final pre-dispatch focus check must also retry one transient miss")
        var changedFieldReads = 0
        let changedFieldAfterRetry = DestinationAccess(frontmost: { front }, focused: { _ in
            changedFieldReads += 1
            return changedFieldReads == 1 ? nil : DestinationFocus(window: window, field: secondField,
                role: "AXTextField", subrole: nil, editable: true, enabled: true)
        }, pasteAtCursor: { false })
        let wrongField = event().captureFocusedFieldAtStart(using: access).validatedAtRelease(using: changedFieldAfterRetry)
        precondition(wrongField.deliveryFailure(using: access) == .targetChanged && changedFieldReads == 2,
            "a different field after a transient release miss must fail sticky")
        var appRetryReads = 0
        let changedAppDuringRetry = DestinationAccess(frontmost: { front }, focused: { _ in
            appRetryReads += 1; front = DestinationApplication(bundleID: "qa.other", processID: 9000)
            return nil
        }, pasteAtCursor: { false })
        let wrongApp = event().captureFocusedFieldAtStart(using: changedAppDuringRetry)
        precondition(wrongApp.deliveryFailure(using: access) == .targetChanged && appRetryReads == 1,
            "do not retry AX lookup when the frontmost app changed")
        front = app
        focused = DestinationFocus(window: window, field: firstField, role: "AXTextArea", subrole: nil, editable: true, enabled: nil)
        let ordinaryTextView = event().captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access)
        precondition(ordinaryTextView.matchesFocusedField(using: access), "editable text area without AXEnabled must remain eligible")
        focused = DestinationFocus(window: window, field: firstField, role: "AXTextField", subrole: nil, editable: true, enabled: true)
        let captured = event().captureFocusedFieldAtStart(using: access)
        let stable = captured.validatedAtRelease(using: access)
        let result = await deliver(stable)
        guard result == .pasteDispatched && dispatches == 1 && clipboard.text == "user clipboard" else {
            print("FAIL: stable accepted-start field must dispatch and preserve clipboard"); exit(1)
        }
        print("PASS: stable same-app/window/field dispatches through production Paster")
        var focusReads = 0
        let unavailableAfterPrepare = DestinationAccess(frontmost: { front }, focused: { _ in
            focusReads += 1
            return focusReads == 1 ? focused : nil
        }, pasteAtCursor: { false })
        let recoveryClipboard = SyntheticClipboard()
        var recoveryCopies = 0
        let lateRecovery = await Paster.deliver("finished result", allowClipboard: { true }, to: stable, isCurrent: { true },
            access: unavailableAfterPrepare, clipboard: recoveryClipboard,
            onCopy: { recoveryCopies += 1 },
            sendCommandV: { dispatches += 1; return true }, wait: {})
        precondition(lateRecovery == .fieldUnverified && recoveryCopies == 0 &&
                     recoveryClipboard.text == "user clipboard" && dispatches == 1,
                     "failed editor verification must restore the original clipboard without dispatch")
        print("PASS: unverified editor after temporary write restores prior clipboard")
        var unsafeReads = 0
        let unsafeAfterPrepare = DestinationAccess(frontmost: { front }, focused: { _ in
            unsafeReads += 1
            return unsafeReads == 1 ? focused : DestinationFocus(window: window, field: firstField,
                role: "AXSecureTextField", subrole: nil, editable: true, enabled: true)
        }, pasteAtCursor: { false })
        let unsafeClipboard = SyntheticClipboard()
        var unsafeCopies = 0
        let lateUnsafe = await Paster.deliver("private result", allowClipboard: { true }, to: stable, isCurrent: { true },
            access: unsafeAfterPrepare, clipboard: unsafeClipboard,
            onCopy: { unsafeCopies += 1 },
            sendCommandV: { dispatches += 1; return true }, wait: {})
        precondition(lateUnsafe == .unsafeField && unsafeCopies == 0 &&
                     unsafeClipboard.text == "user clipboard" && dispatches == 1,
                     "known unsafe focus after temporary clipboard write must restore rather than recover-copy")
        let missingAccess = DestinationAccess(frontmost: { front }, focused: { _ in
            preconditionFailure("revoked access must not read the focused field")
        }, trusted: { false }, pasteAtCursor: { false })
        let beforeRevoked = clipboard.changeCount
        let revoked = await Paster.deliver("synthetic dictation", allowClipboard: { true }, to: stable, isCurrent: { true }, access: missingAccess,
            clipboard: clipboard, sendCommandV: { dispatches += 1; return true }, wait: {})
        precondition(revoked == .accessibilityMissing && clipboard.changeCount == beforeRevoked && dispatches == 1,
            "revoked Accessibility after release must report a distinct recoverable status without mutating clipboard")
        var trustReads = 0
        let revokedDuringLookup = DestinationAccess(frontmost: { front }, focused: { _ in nil }, trusted: {
            trustReads += 1
            return trustReads != 2
        }, pasteAtCursor: { false })
        let interrupted = event().captureFocusedFieldAtStart(using: revokedDuringLookup)
        precondition(interrupted.deliveryFailure(using: access) == .accessibilityMissing,
            "a transient Accessibility loss during AX lookup needs the permission-recovery reason, not focus changed")

        var pending = DictationLifecycle()
        func blocked(_ target: DictationDestination, _ label: String) async {
            let before = clipboard.changeCount
            let count = dispatches
            let status = await deliver(target)
            if status != .pasteDispatched { pending.recover("synthetic dictation", operation: UUID(), notice: "Ready to copy") }
            precondition(status != .pasteDispatched && dispatches == count && clipboard.changeCount == before, label)
        }
        focused = DestinationFocus(window: window, field: secondField, role: "AXTextField", subrole: nil, editable: true, enabled: true)
        let changedAtRelease = captured.validatedAtRelease(using: access)
        await blocked(changedAtRelease, "changed field at release must not paste")
        focused = DestinationFocus(window: window, field: firstField, role: "AXTextField", subrole: nil, editable: true, enabled: true)
        await blocked(changedAtRelease.validatedAtRelease(using: access), "failed release must remain blocked on retry even if focus returns")
        focused = DestinationFocus(window: window, field: secondField, role: "AXTextField", subrole: nil, editable: true, enabled: true)
        await blocked(stable, "field changed after release must not paste")
        focused = DestinationFocus(window: window, field: firstField, role: "AXTextField", subrole: "AXSecureTextField", editable: true, enabled: true)
        let secure = event().captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access)
        precondition(secure.deliveryFailure(using: access) == .unsafeField,
            "known secure target must not share the unknown-editor recovery reason")
        await blocked(secure, "secure field")
        focused = DestinationFocus(window: window, field: firstField, role: "AXTextField", subrole: nil, editable: false, enabled: true)
        let readOnly = event().captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access)
        precondition(readOnly.deliveryFailure(using: access) == .unsafeField,
            "known read-only target must not share the unknown-editor recovery reason")
        await blocked(readOnly, "noneditable field")
        focused = DestinationFocus(window: window, field: firstField, role: "AXTextArea", subrole: nil, editable: true, enabled: false)
        await blocked(event().captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access), "explicitly disabled field")
        focused = nil
        let unreadable = event().captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access)
        let unreadableStatus = await deliver(unreadable)
        precondition(unreadableStatus == .fieldUnverified && clipboard.changeCount == beforeRevoked && dispatches == 1,
            "unreadable focused field must report field-unverified without dispatch")
        pending.recover("synthetic dictation", operation: UUID(), notice: "Ready to copy")
        front = DestinationApplication(bundleID: "qa.other", processID: 9000)
        let queryCount = queries
        await blocked(event().captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access), "different event/start app")
        precondition(queries == queryCount, "do not inspect a different app's field")
        precondition(pending.pending.count == 8 && pending.pending.allSatisfy { $0.text == "synthetic dictation" })
        print("PASS: changed/secure/noneditable/unverifiable targets retain Copy without clipboard mutation; failed release stays failed")

        let originalEditor = DestinationFocus(window: window, field: firstField, role: "AXTextArea",
                                              subrole: nil, editable: true, enabled: true)
        let otherEditor = DestinationFocus(window: window, field: secondField, role: "AXTextArea",
                                           subrole: nil, editable: true, enabled: true)
        let otherApp = DestinationApplication(bundleID: "qa.other", processID: 9000)
        front = app
        focused = originalEditor
        let beforeRelease = event().captureFocusedFieldAtStart(using: cursor).captureReturnField(using: cursor)
        let normalRelease = beforeRelease.validatedAtRelease(using: cursor)
        front = otherApp
        let awayAtRelease = beforeRelease.validatedAtRelease(using: cursor)

        func attemptReturn(_ target: DictationDestination, using lookup: DestinationAccess = cursor,
                           until deadline: ContinuousClock.Instant = .now.advanced(by: .seconds(2)),
                           current: () -> Bool = { true }, whileWaiting: (Bool) -> Void = { _ in },
                           board: SyntheticClipboard? = nil,
                           expectedDispatches: Int) async -> DeliveryStatus {
            let board = board ?? SyntheticClipboard()
            var count = 0
            let result = await Paster.deliver("return to this editor", allowClipboard: { true }, to: target,
                isCurrent: current, access: lookup, clipboard: board, returnBy: deadline, onFocusWait: whileWaiting,
                sendCommandV: {
                    precondition(front == app && focused?.sameIdentity(as: originalEditor) == true)
                    ClipboardEditor.insert(board.text)
                    count += 1
                    return true
                }, wait: {})
            precondition(count == expectedDispatches && board.text == "user clipboard")
            return result
        }
        let openAppAgain = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            front = app
            focused = otherEditor
            try? await Task.sleep(for: .milliseconds(180))
            focused = originalEditor
        }
        var waitingChanges = [Bool]()
        let returned = await attemptReturn(awayAtRelease, whileWaiting: { waitingChanges.append($0) },
                                           expectedDispatches: 1)
        await openAppAgain.value
        precondition(returned == .pasteDispatched && waitingChanges == [true, false],
                     "default Current field must recover the verified start field after an app switch at release")
        focused = otherEditor
        let expired = await attemptReturn(normalRelease, until: .now.advanced(by: .milliseconds(40)),
                                          expectedDispatches: 0)
        focused = originalEditor
        precondition(expired == .targetChanged, "the other editor in the same window must time out")
        let tooLate = await attemptReturn(normalRelease, until: .now.advanced(by: .seconds(-1)),
                                          expectedDispatches: 0)
        precondition(tooLate == .copyAvailable, "a result ready after the deadline must not paste even into the original field")
        let snapshot = SyntheticClipboard()
        snapshot.onSnapshot = { focused = otherEditor }
        let lostDuringSnapshot = await attemptReturn(awayAtRelease, board: snapshot, expectedDispatches: 0)
        precondition(lostDuringSnapshot == .copyAvailable && snapshot.writes == 0,
                     "a recovered paste must recheck the editor before writing to the clipboard")
        var returnIsCurrent = true
        let cancelledReturn = await attemptReturn(normalRelease, current: { returnIsCurrent },
            whileWaiting: { waiting in if waiting { returnIsCurrent = false; focused = originalEditor } }, expectedDispatches: 0)
        precondition(cancelledReturn == .copyAvailable, "a superseded result must not paste even if its field returns")
        let permissionsLost = DestinationAccess(frontmost: { front }, focused: { _ in focused },
                                                trusted: { false }, pasteAtCursor: { true })
        let untrusted = await attemptReturn(awayAtRelease, using: permissionsLost, expectedDispatches: 0)
        precondition(untrusted == .accessibilityMissing)
        let unavailableAtStart = await attemptReturn(unreadable, expectedDispatches: 0)
        precondition(unavailableAtStart == .fieldUnverified, "a missing start field cannot bind after release")
        print("PASS: return to original editor, wrong field, expiry, clipboard snapshot race and cancellation")

        front = app
        focused = DestinationFocus(window: window, field: firstField, role: "AXTextField", subrole: nil, editable: true, enabled: true)
        let latest = DictationDestination(bundleID: app.bundleID, processID: app.processID, appName: "Synthetic", clipboardVersion: clipboard.changeCount)
            .captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access)
        clipboard.onSnapshot = { clipboard.text = "newer user copy"; clipboard.changeCount += 1 }
        let writes = clipboard.writes
        let copiedDuringSnapshot = await deliver(latest)
        precondition(copiedDuringSnapshot == .copyAvailable && clipboard.writes == writes && clipboard.text == "newer user copy")
        print("PASS: clipboard change during lazy snapshot aborts before temporary replacement")
        clipboard.onSnapshot = nil
        clipboard.failWrite = true
        let failureTarget = DictationDestination(bundleID: app.bundleID, processID: app.processID, appName: "Synthetic", clipboardVersion: clipboard.changeCount)
            .captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access)
        let failedWrite = await deliver(failureTarget)
        guard failedWrite == .copyAvailable && clipboard.text == "newer user copy" else {
            print("FAIL: failed pasteboard write cleared the user's clipboard without restoring it"); exit(1)
        }
        print("PASS: failed temporary write restores only its owned clipboard")
        clipboard.failWrite = false
        let cancellationTarget = DictationDestination(bundleID: app.bundleID, processID: app.processID, appName: "Synthetic", clipboardVersion: clipboard.changeCount)
            .captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access)
        var task: Task<DeliveryStatus, Never>?
        var consumer: Task<String, Never>?
        let started = Date()
        task = Task { @MainActor in
            await Paster.deliver("synthetic dictation", allowClipboard: { true }, to: cancellationTarget, isCurrent: { true }, access: access,
                clipboard: clipboard, sendCommandV: {
                    task?.cancel()
                    consumer = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(75))
                        return clipboard.text
                    }
                    return true
                })
        }
        _ = await task!.value
        let consumed = await consumer!.value
        precondition(consumed == "synthetic dictation", "cancelled dispatch restored before the delayed consumer read")
        guard Date().timeIntervalSince(started) >= 0.20, clipboard.text == "newer user copy" else {
            print("FAIL: cancellation shortened post-dispatch clipboard consumption wait"); exit(1)
        }
        print("PASS: cancelled dispatch retains dictation for a 75 ms delayed consumer, then restores after the bounded wait")
        let keepTarget = event().captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access)
        let keptClipboard = SyntheticClipboard()
        var keptDispatches = 0; var keptCopies = 0
        let kept = await Paster.deliver("final rewritten text", allowClipboard: { true }, to: keepTarget, isCurrent: { true }, access: access,
            clipboard: keptClipboard, keepOnClipboard: true, onCopy: { keptCopies += 1 },
            sendCommandV: { keptDispatches += 1; ClipboardEditor.insert(keptClipboard.text); return true }, wait: {})
        precondition(kept == .pasteDispatched && keptDispatches == 1 && keptCopies == 1 &&
                     keptClipboard.text == "final rewritten text",
                     "opted-in copy must retain exactly the finished text after paste dispatch")
        let newerClipboard = SyntheticClipboard(); var newerCopies = 0
        let newer = await Paster.deliver("dictated text", allowClipboard: { true }, to: keepTarget, isCurrent: { true }, access: access,
            clipboard: newerClipboard, keepOnClipboard: true, onCopy: { newerCopies += 1 },
            sendCommandV: { ClipboardEditor.insert(newerClipboard.text); return true }, wait: {
                newerClipboard.text = "newer user copy"; newerClipboard.changeCount += 1
            })
        precondition(newer == .pasteDispatched && newerCopies == 0 && newerClipboard.text == "newer user copy",
                     "a newer copy during delivery must win over automatic dictation copy")
        let disabledClipboard = SyntheticClipboard(); var disabledCopies = 0; var stillEnabled = true
        let turnedOff = await Paster.deliver("dictated text", allowClipboard: { true }, to: keepTarget, isCurrent: { true }, access: access,
            clipboard: disabledClipboard, keepOnClipboard: true, shouldKeep: { stillEnabled },
            onCopy: { disabledCopies += 1 }, sendCommandV: { ClipboardEditor.insert(disabledClipboard.text); return true },
            wait: { stillEnabled = false })
        precondition(turnedOff == .pasteDispatched && disabledCopies == 0 && disabledClipboard.text == "user clipboard",
                     "turning Copy off while paste is in flight must restore the original clipboard")
        let cancelledClipboard = SyntheticClipboard(); var cancelledCopies = 0; var stillCurrent = true
        let cancelledAfterDispatch = await Paster.deliver("dictated text", allowClipboard: { true }, to: keepTarget,
            isCurrent: { stillCurrent }, access: access, clipboard: cancelledClipboard,
            keepOnClipboard: true, onCopy: { cancelledCopies += 1 },
            sendCommandV: { ClipboardEditor.insert(cancelledClipboard.text); return true }, wait: { stillCurrent = false })
        precondition(cancelledAfterDispatch == .pasteDispatched && cancelledCopies == 0 &&
                     cancelledClipboard.text == "user clipboard",
                     "superseding a take during paste wait must restore its owned clipboard")
        let failedClipboard = SyntheticClipboard(); var failedCopies = 0
        let failed = await Paster.deliver("dictated text", allowClipboard: { true }, to: keepTarget, isCurrent: { true }, access: access,
            clipboard: failedClipboard, keepOnClipboard: true, onCopy: { failedCopies += 1 },
            sendCommandV: { false }, wait: {})
        precondition(failed == .copyAvailable && failedCopies == 1 && failedClipboard.text == "dictated text",
                     "failed paste dispatch may retain the owned clipboard without claiming insertion")
        let staleClipboard = SyntheticClipboard()
        let stale = await Paster.deliver("must stay private", allowClipboard: { true }, to: keepTarget, isCurrent: { false }, access: access,
            clipboard: staleClipboard, keepOnClipboard: true, sendCommandV: { true }, wait: {})
        precondition(stale == .copyAvailable && staleClipboard.text == "user clipboard",
                     "cancelled takes must not auto-copy")
        print("PASS: opt-in clipboard retention, newer-copy ownership, failed-dispatch copy and stale-take protection")
    }
}
