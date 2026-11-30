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
        let app = DestinationApplication(bundleID: "qa.synthetic", processID: 7000)
        let window = AXUIElementCreateApplication(7001)
        let firstField = AXUIElementCreateApplication(7002)
        let secondField = AXUIElementCreateApplication(7003)
        var front: DestinationApplication? = app
        var focused: DestinationFocus? = DestinationFocus(window: window, field: firstField,
            role: "AXTextField", subrole: nil, editable: true, enabled: true)
        var queries = 0
        let access = DestinationAccess(frontmost: { front }, focused: { _ in queries += 1; return focused })
        func event() -> DictationDestination {
            DictationDestination(bundleID: app.bundleID, processID: app.processID, appName: "Synthetic", clipboardVersion: 9)
        }
        var dispatches = 0
        let clipboard = SyntheticClipboard()
        func deliver(_ target: DictationDestination) async -> DeliveryStatus {
            await Paster.deliver("synthetic dictation", to: target, isCurrent: { true }, access: access,
                clipboard: clipboard, sendCommandV: { dispatches += 1; return true }, wait: {})
        }
        let captured = event().captureFocusedFieldAtStart(using: access)
        let stable = captured.validatedAtRelease(using: access)
        let result = await deliver(stable)
        guard result == .pasteDispatched && dispatches == 1 && clipboard.text == "user clipboard" else {
            print("FAIL: stable accepted-start field must dispatch and preserve clipboard"); exit(1)
        }
        print("PASS: stable same-app/window/field dispatches through production Paster")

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
        await blocked(event().captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access), "secure field")
        focused = DestinationFocus(window: window, field: firstField, role: "AXTextField", subrole: nil, editable: false, enabled: true)
        await blocked(event().captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access), "noneditable field")
        focused = nil
        await blocked(event().captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access), "denied/unverifiable AX")
        front = DestinationApplication(bundleID: "qa.other", processID: 9000)
        let queryCount = queries
        await blocked(event().captureFocusedFieldAtStart(using: access).validatedAtRelease(using: access), "different event/start app")
        precondition(queries == queryCount, "do not inspect a different app's field")
        precondition(pending.pending.count == 7 && pending.pending.allSatisfy { $0.text == "synthetic dictation" })
        print("PASS: changed/secure/noneditable/unverifiable targets retain Copy without clipboard mutation; failed release stays failed")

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
            await Paster.deliver("synthetic dictation", to: cancellationTarget, isCurrent: { true }, access: access,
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
    }
}
