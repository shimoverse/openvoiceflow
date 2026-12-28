import AppKit
import ApplicationServices
import CoreGraphics

enum DeliveryStatus: Equatable {
    case pasteDispatched, pasteUnconfirmed, copyAvailable, targetChanged, fieldUnverified, unsafeField, accessibilityMissing

    init(_ failure: DestinationFailure) {
        switch failure {
        case .targetChanged: self = .targetChanged
        case .fieldUnverified: self = .fieldUnverified
        case .unsafeField: self = .unsafeField
        case .accessibilityMissing: self = .accessibilityMissing
        }
    }
}

enum PasteFailureDetail: String {
    case superseded, clipboardChanged, clipboardSnapshotFailed, clipboardWriteFailed, pasteEventFailed
    // Local History only. The remote reporter keeps its existing categories.
    case selectionUnavailable, directInputUnsupported, textEventUnsupported
    case writeTimedOut, writeRejected, clipboardUnread, pasteUnverified
    case caretMismatch, rangeUnavailable, textMismatch, focusLostAfterInput
}

/// Owns the final serialized transaction; tests inject clipboard/focus boundaries.
@MainActor final class SafeDelivery {
    private(set) var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    // A new hold may begin during the preceding app's clipboard read.
    // Wait for its restore, then recheck the new take, target and clipboard.
    func waitForIdle() async {
        while busy {
            await withCheckedContinuation { waiters.append($0) }
        }
    }

    private func finish() {
        busy = false
        let ready = waiters
        waiters.removeAll()
        for waiter in ready { waiter.resume() }
    }

    func direct(_ insert: () async -> DeliveryStatus) async -> DeliveryStatus {
        guard !busy else { return .copyAvailable }
        busy = true
        defer { finish() }
        return await insert()
    }

    func deliver(expectedClipboard: Int, current: () -> Bool, targetStatus: () -> DeliveryStatus?,
                 clipboardVersion: () -> Int, prepare: () -> Int?, dispatch: () -> Bool,
                 restore: () -> Void, wait: () async -> Void,
                 keepOnClipboard: Bool = false, shouldKeep: () -> Bool = { true },
                 onCopy: () -> Void = {},
                 onFailure: (PasteFailureDetail) -> Void = { _ in }) async -> DeliveryStatus {
        guard !busy, current() else { onFailure(.superseded); return .copyAvailable }
        if let failure = targetStatus() { return failure }
        guard clipboardVersion() == expectedClipboard else { onFailure(.clipboardChanged); return .copyAvailable }
        busy = true
        defer { finish() }
        guard let ownership = prepare() else { return .copyAvailable }
        let failure = targetStatus()
        guard failure == nil, current(), clipboardVersion() == ownership else {
            if clipboardVersion() == ownership {
                if current() && keepOnClipboard && shouldKeep() { onCopy() }
                else { restore() }
            }
            if failure == nil { onFailure(current() ? .clipboardChanged : .superseded) }
            return failure ?? .targetChanged
        }
        guard dispatch() else {
            onFailure(.pasteEventFailed)
            if clipboardVersion() == ownership {
                if keepOnClipboard && shouldKeep() && current() { onCopy() }
                else { restore() }
            }
            return .copyAvailable
        }
        await wait()
        if clipboardVersion() == ownership {
            if keepOnClipboard && shouldKeep() && current() { onCopy() }
            else { restore() }
        }
        return .pasteDispatched
    }
}

struct PasteboardWriteResult {
    let written: Bool
    let ownership: Int
    var didProvideText: (() -> Bool)? = nil
}

@MainActor protocol DictationPasteboard {
    var changeCount: Int { get }
    func expectedVersion(for captured: Int) -> Int
    func snapshot() -> [[NSPasteboard.PasteboardType: Data]]?
    func replace(with text: String) -> PasteboardWriteResult
    func offerTemporaryText(_ text: String) -> PasteboardWriteResult
    func restore(_ saved: [[NSPasteboard.PasteboardType: Data]])
}

extension DictationPasteboard {
    func expectedVersion(for captured: Int) -> Int { captured }
    func offerTemporaryText(_ text: String) -> PasteboardWriteResult { replace(with: text) }
}

@MainActor final class SystemDictationPasteboard: DictationPasteboard {
    private let board: NSPasteboard
    private var lastWrite: Int?
    private var lastRestore: (temporary: Int, restored: Int)?

    init(_ board: NSPasteboard = .general) { self.board = board }

    // A take starting during our temporary paste captured its change count.
    // Accept only the exact restore we performed. Any other copy still wins.
    func expectedVersion(for captured: Int) -> Int {
        guard let lastRestore, captured == lastRestore.temporary else { return captured }
        return lastRestore.restored
    }

    var changeCount: Int { board.changeCount }
    func snapshot() -> [[NSPasteboard.PasteboardType: Data]]? {
        var saved: [[NSPasteboard.PasteboardType: Data]] = []
        guard let items = board.pasteboardItems else {
            return board.types?.isEmpty == false ? nil : []
        }
        for item in items {
            guard !item.types.isEmpty else { return nil }
            var values: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                guard let data = item.data(forType: type) else { return nil }
                values[type] = data
            }
            saved.append(values)
        }
        return saved
    }
    func replace(with text: String) -> PasteboardWriteResult {
        let ownership = board.clearContents()
        lastWrite = ownership
        return PasteboardWriteResult(written: board.setString(text, forType: .string), ownership: ownership)
    }
    // Serve temporary pastes on demand in every app. Explicit and retained
    // copies must be available even after OpenVoiceFlow quits.
    func offerTemporaryText(_ text: String) -> PasteboardWriteResult {
        let item = NSPasteboardItem()
        let provider = TemporaryTextProvider(text)
        guard item.setDataProvider(provider, forTypes: [.string]) else { return replace(with: text) }
        let ownership = board.clearContents()
        lastWrite = ownership
        return PasteboardWriteResult(written: board.writeObjects([item]), ownership: ownership,
                                     didProvideText: { provider.didProvideText })
    }
    func restore(_ saved: [[NSPasteboard.PasteboardType: Data]]) {
        let items = saved.map { values -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in values { item.setData(data, forType: type) }
            return item
        }
        guard let temporary = lastWrite, board.changeCount == temporary else { return }
        let restored = board.clearContents()
        if items.isEmpty || board.writeObjects(items) {
            lastRestore = (temporary, restored)
        }
    }
}

/// The first request can come from a clipboard manager. This signal is only
/// used to flag unread pastes. It cannot identify the reader or prove insertion.
private final class TemporaryTextProvider: NSObject, NSPasteboardItemDataProvider {
    private let text: String
    private let lock = NSLock()
    private var provided = false
    var didProvideText: Bool { lock.withLock { provided } }

    init(_ text: String) { self.text = text }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                    provideDataForType type: NSPasteboard.PasteboardType) {
        if type == .string && item.setString(text, forType: type) {
            lock.withLock { provided = true }
        }
    }
}

@MainActor enum Paster {
    private static let delivery = SafeDelivery()
    private static let temporaryClipboard = SystemDictationPasteboard()
    private static let observationWindow = Duration.milliseconds(250)
    private static let observationStep = Duration.milliseconds(16)

    static func waitForPendingPaste() async {
        await delivery.waitForIdle()
    }

    /// Explicit Copy is a user request to replace the clipboard, not permission
    /// to destroy it if writing fails or a newer copy arrives during snapshotting.
    static func copy(_ text: String, expectedClipboard: Int? = nil,
                     isCurrent: (() -> Bool)? = nil, clipboard: DictationPasteboard? = nil) -> Bool {
        let clipboard = clipboard ?? SystemDictationPasteboard()
        let current = isCurrent ?? { true }
        let before = clipboard.changeCount
        guard current(), expectedClipboard.map({ $0 == before }) ?? true,
              let saved = clipboard.snapshot(), current(), clipboard.changeCount == before else { return false }
        let write = clipboard.replace(with: text)
        guard write.written, current(), clipboard.changeCount == write.ownership else {
            if clipboard.changeCount == write.ownership { clipboard.restore(saved) }
            return false
        }
        return true
    }
    static func deliver(_ text: String, allowClipboard: @escaping () -> Bool, to target: DictationDestination,
                        isCurrent: () -> Bool, access: DestinationAccess = .live,
                        clipboard: DictationPasteboard? = nil,
                        keepOnClipboard: Bool = false, shouldKeep: () -> Bool = { true },
                        onCopy: () -> Void = {},
                        onExtendedWait: () -> Void = {},
                        onWait: (_ countAsDelivered: Bool) -> Void = { _ in },
                        onFailure: (PasteFailureDetail) -> Void = { _ in },
                        postTextEvent: (CGEvent, pid_t) -> Void = { $0.postToPid($1) },
                        sendCommandV: (() -> Bool)? = nil,
                        wait: (() async -> Void)? = nil) async -> DeliveryStatus {
        let mayUseClipboard = allowClipboard()
        // A completed result may be superseded while the previous editor
        // acknowledges its input. Preserve the final text before suspending.
        if delivery.busy && isCurrent() { onWait(false) }
        await delivery.waitForIdle()
        if !mayUseClipboard || !allowClipboard() {
            return await delivery.direct {
                await insert(text, into: target, access: access, isCurrent: isCurrent,
                             postTextEvent: postTextEvent, onWait: onWait, onFailure: onFailure)
            }
        }
        let clipboard = clipboard ?? temporaryClipboard
        func canWrite() -> Bool { isCurrent() && allowClipboard() }
        let expected = clipboard.expectedVersion(for: target.clipboardVersion)
        var saved: [[NSPasteboard.PasteboardType: Data]] = []
        var didProvideText: (() -> Bool)?
        var writtenVersion: Int?
        var pasteStart: (field: AXUIElement, selection: NSRange, start: Int)?
        var inserted = false
        func checkPaste() {
            guard !inserted, let pasteStart, target.deliveryFailure(using: access, retry: false) == nil else { return }
            inserted = confirmationFailure(text, in: pasteStart.field, at: pasteStart.start) == nil
        }
        let status = await delivery.deliver(expectedClipboard: expected, current: { canWrite() },
            targetStatus: {
                if !target.requiresVerifiedEditor { return target.deliveryFailure(using: access).map(DeliveryStatus.init) }
                if let pasteStart {
                    // A final focus retry could outlive the selection we just checked.
                    guard selectedRange(pasteStart.field) == pasteStart.selection else { return .targetChanged }
                    return target.deliveryFailure(using: access, retry: false).map(DeliveryStatus.init)
                }
                // Capture before even a lazy clipboard snapshot. Without a
                // selection we cannot detect a draft selected during preparation.
                let (focus, failure) = target.directInsertionFocus(using: access)
                guard let focus else { return .init(failure ?? .fieldUnverified) }
                guard let range = selectedRange(focus.field) else {
                    onFailure(.selectionUnavailable)
                    return .fieldUnverified
                }
                pasteStart = (focus.field, range, insertionStart(target, focus.field, range))
                return nil
            }, clipboardVersion: { clipboard.changeCount },
            prepare: {
                guard let snapshot = clipboard.snapshot() else { onFailure(.clipboardSnapshotFailed); return nil }
                saved = snapshot
                // Lazy pasteboard providers can block while another process copies.
                // Abort BEFORE replacing a newer value, not only before Cmd-V.
                guard canWrite() else { onFailure(.superseded); return nil }
                guard clipboard.changeCount == expected else { onFailure(.clipboardChanged); return nil }
                let write = keepOnClipboard
                    ? clipboard.replace(with: text) : clipboard.offerTemporaryText(text)
                didProvideText = write.didProvideText
                writtenVersion = write.ownership
                guard write.written else {
                    onFailure(.clipboardWriteFailed)
                    if clipboard.changeCount == write.ownership { clipboard.restore(saved) }
                    return nil
                }
                return write.ownership
            }, dispatch: {
                sendCommandV?() ?? postCommandV(to: target.requiresVerifiedEditor ? target.processID : nil)
            }, restore: { clipboard.restore(saved) },
            wait: {
                // Always send first. History work overlaps the clipboard hold
                // and a promised paste stays pending until a read is observed.
                let sentAt = ContinuousClock.now
                let extended = !keepOnClipboard || target.requiresVerifiedEditor
                if !keepOnClipboard && !target.requiresVerifiedEditor { onExtendedWait() }
                onWait(!target.requiresVerifiedEditor && didProvideText == nil)
                if let wait {
                    await wait()
                    checkPaste()
                } else {
                    // Do not shorten the hold on cancellation or the first
                    // read. A clipboard manager can beat the actual editor.
                    await Task { @MainActor in
                        let deadline = sentAt.advanced(by: extended ? .seconds(2) : .milliseconds(250))
                        while true {
                            checkPaste()
                            guard ContinuousClock.now < deadline, clipboard.changeCount == writtenVersion, allowClipboard() else { break }
                            // Observe the edit before continued typing moves the
                            // caret. Never send again or shorten the clipboard hold.
                            let now = ContinuousClock.now
                            let observing = pasteStart != nil && !inserted && now < sentAt.advanced(by: observationWindow)
                            let next = now.advanced(by: observing ? observationStep : .milliseconds(250))
                            try? await Task.sleep(until: min(next, deadline), clock: .continuous)
                        }
                    }.value
                }
            }, keepOnClipboard: keepOnClipboard, shouldKeep: shouldKeep, onCopy: onCopy, onFailure: onFailure)
        guard status == .pasteDispatched else { return status }
        if didProvideText?() == false { onFailure(.clipboardUnread); return .pasteUnconfirmed }
        if target.requiresVerifiedEditor && !inserted { onFailure(.pasteUnverified); return .pasteUnconfirmed }
        return status
    }

    private static func insert(_ text: String, into target: DictationDestination, access: DestinationAccess,
                               isCurrent: () -> Bool, postTextEvent: (CGEvent, pid_t) -> Void,
                               onWait: (Bool) -> Void, onFailure: (PasteFailureDetail) -> Void) async -> DeliveryStatus {
        guard isCurrent() else { return .copyAvailable }
        let (focus, failure) = target.directInsertionFocus(using: access)
        guard let focus else { return .init(failure ?? .fieldUnverified) }
        let field = focus.field
        var writable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &writable) == .success,
              writable.boolValue else {
            onFailure(.directInputUnsupported)
            return .fieldUnverified
        }
        guard let selection = selectedRange(field) else {
            onFailure(.selectionUnavailable)
            return .fieldUnverified
        }
        let start = insertionStart(target, field, selection)
        guard selection.location <= Int.max - text.utf16.count else { return .fieldUnverified }
        // Discord and ChatGPT advertise writable AXSelectedText and can return
        // success while leaving the composer empty. Choose one input method
        // BEFORE writing. Retrying an ambiguous write can duplicate text.
        let usesTextEvent = target.requiresVerifiedEditor && (focus.role == "AXTextArea" || target.bundleID != "com.openai.codex")
        let events = usesTextEvent ? textEvents(text) : nil
        if usesTextEvent && events == nil { onFailure(.textEventUnsupported); return .fieldUnverified }

        let (current, currentFailure) = target.directInsertionFocus(using: access)
        guard let current, current.sameIdentity(as: focus) else { return .init(currentFailure ?? .targetChanged) }
        guard let checked = selectedRange(field) else { onFailure(.selectionUnavailable); return .fieldUnverified }
        guard checked == selection, isCurrent(), target.matchesApplication(using: access) else { return .targetChanged }

        if let (down, up) = events {
            // Even the final selection read can block long enough for a
            // different field in this process to receive focus.
            if let failure = target.deliveryFailure(using: access, retry: false) { return .init(failure) }
            guard isCurrent(), !Task.isCancelled else { return .copyAvailable }
            postTextEvent(down, target.processID)
            postTextEvent(up, target.processID)
            // The event is asynchronous. Only observe the original editor,
            // stopping as soon as it acknowledges the exact inserted range.
            let deadline = ContinuousClock.now.advanced(by: observationWindow)
            guard var issue = confirmationFailure(text, in: field, at: start) else { return .pasteDispatched }
            onWait(false)
            while ContinuousClock.now < deadline && isCurrent() && !Task.isCancelled {
                do { try await Task.sleep(for: observationStep) }
                catch { break }
                guard isCurrent() else { break }
                guard target.deliveryFailure(using: access, retry: false) == nil else {
                    issue = .focusLostAfterInput
                    break
                }
                guard let failure = confirmationFailure(text, in: field, at: start) else { return .pasteDispatched }
                issue = failure
            }
            onFailure(issue)
            return .pasteUnconfirmed
        }

        let result = AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString)
        if result == .cannotComplete { onFailure(.writeTimedOut); return .pasteUnconfirmed }
        guard result == .success else { onFailure(.writeRejected); return .fieldUnverified }
        if let issue = confirmationFailure(text, in: field, at: start) {
            onFailure(issue)
            return .pasteUnconfirmed
        }
        return .pasteDispatched
    }

    // Discord exposes an empty Slate composer as a zero-width marker and
    // newline. Its first edit removes both. Normalize only this exact initial
    // state, never search an existing draft for a matching substring.
    private static func insertionStart(_ target: DictationDestination, _ field: AXUIElement,
                                       _ selection: NSRange) -> Int {
        guard target.bundleID == "com.hnc.Discord", selection == NSRange(location: 1, length: 0)
        else { return selection.location }
        var count: CFTypeRef?
        var marker = CFRange(location: 0, length: 2)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXNumberOfCharactersAttribute as CFString, &count) == .success,
              count as? Int == 2, let range = AXValueCreate(.cfRange, &marker),
              AXUIElementCopyParameterizedAttributeValue(field, kAXStringForRangeParameterizedAttribute as CFString,
                                                         range, &value) == .success,
              value as? String == "\u{FEFF}\n" else { return selection.location }
        return 0
    }

    private static func confirmationFailure(_ text: String, in field: AXUIElement, at start: Int) -> PasteFailureDetail? {
        let length = text.utf16.count
        let (end, overflow) = start.addingReportingOverflow(length)
        var range = CFRange(location: start, length: length)
        var inserted: CFTypeRef?
        guard !overflow, let caret = selectedRange(field) else { return .selectionUnavailable }
        guard caret == NSRange(location: end, length: 0) else { return .caretMismatch }
        guard let value = AXValueCreate(.cfRange, &range),
              AXUIElementCopyParameterizedAttributeValue(field, kAXStringForRangeParameterizedAttribute as CFString,
                                                        value, &inserted) == .success,
              let observed = inserted as? String else { return .rangeUnavailable }
        return observed.utf16.elementsEqual(text.utf16) ? nil : .textMismatch
    }

    /// A single Unicode payload, never a sequence of simulated shortcuts,
    /// Return presses, or chunks that could land in different fields.
    private static func textEvents(_ text: String) -> (CGEvent, CGEvent)? {
        guard !text.isEmpty, text.utf16.count <= Int(UInt16.max),
              !text.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }),
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { return nil }
        down.flags = []
        up.flags = []
        let payload = Array(text.utf16)
        down.keyboardSetUnicodeString(stringLength: payload.count, unicodeString: payload)
        // CoreGraphics can silently truncate a large payload.
        var encoded = 0
        down.keyboardGetUnicodeString(maxStringLength: 0, actualStringLength: &encoded, unicodeString: nil)
        guard encoded == payload.count else { return nil }
        return (down, up)
    }

    private static func selectedRange(_ field: AXUIElement) -> NSRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0 else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    private static func postCommandV(to pid: pid_t?) -> Bool {
        guard AXIsProcessTrusted(), let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false) else { return false }
        down.flags = .maskCommand; up.flags = .maskCommand
        if let pid {
            down.postToPid(pid)
            up.postToPid(pid)
        } else {
            down.post(tap: .cgAnnotatedSessionEventTap)
            up.post(tap: .cgAnnotatedSessionEventTap)
        }
        return true
    }
}
