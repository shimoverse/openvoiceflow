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
    case caretMismatch, rangeUnavailable, textMismatch, focusLostAfterInput, returnWindowExpired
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
    static func deliver(_ text: String, allowClipboard: @escaping () -> Bool, to destination: DictationDestination,
                        isCurrent: () -> Bool, access: DestinationAccess = .live,
                        clipboard: DictationPasteboard? = nil,
                        allowWindowOnlyPaste: Bool = true,
                        returnBy deadline: ContinuousClock.Instant? = nil,
                        keepOnClipboard: Bool = false, shouldKeep: () -> Bool = { true },
                        onCopy: () -> Void = {},
                        onFocusWait: (_ waiting: Bool) -> Void = { _ in },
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
        var target = destination
        var returned = false
        func beforeDeadline() -> Bool { deadline.map { ContinuousClock.now < $0 } ?? true }
        func canSend() -> Bool { isCurrent() && !Task.isCancelled && beforeDeadline() }
        guard beforeDeadline() else { onFailure(.returnWindowExpired); return .copyAvailable }
        if let deadline, let candidate = target.returnCandidate(using: access),
           let failure = target.deliveryFailure(using: access, retry: false) {
            guard failure != .accessibilityMissing else { return .accessibilityMissing }
            guard canSend() else { return .copyAvailable }
            onFocusWait(true)
            defer { onFocusWait(false) }
            while canSend(), candidate.returnCandidate(using: access) != nil {
                switch candidate.deliveryFailure(using: access, retry: false) {
                case nil:
                    target = candidate
                    returned = true
                case .accessibilityMissing:
                    return .accessibilityMissing
                default:
                    break
                }
                if returned { break }
                let next = min(deadline, ContinuousClock.now.advanced(by: .milliseconds(150)))
                do { try await Task.sleep(until: next, clock: .continuous) }
                catch { return .copyAvailable }
            }
            guard beforeDeadline() else { onFailure(.returnWindowExpired); return .init(failure) }
            guard returned, canSend() else { return .copyAvailable }
            await delivery.waitForIdle()
        }
        if !mayUseClipboard || !allowClipboard() {
            return await delivery.direct {
                await insert(text, into: target, access: access, isCurrent: isCurrent, canSend: canSend,
                             postTextEvent: postTextEvent, onWait: onWait, onFailure: onFailure)
            }
        }
        let clipboard = clipboard ?? temporaryClipboard
        func canWrite() -> Bool { isCurrent() && allowClipboard() }
        let expected = clipboard.expectedVersion(for: target.clipboardVersion)
        var saved: [[NSPasteboard.PasteboardType: Data]] = []
        var didProvideText: (() -> Bool)?
        var writtenVersion: Int?
        var pasteStart: (focus: DestinationFocus, selection: Selection, start: Int?)?
        func preparedTargetFailure() -> DeliveryStatus? {
            guard let pasteStart, selection(in: pasteStart.focus) == pasteStart.selection else { return .targetChanged }
            return target.deliveryFailure(using: access, retry: false).map(DeliveryStatus.init)
        }
        var inserted = false
        func checkPaste() {
            guard !inserted, let pasteStart, let start = pasteStart.start,
                  target.deliveryFailure(using: access, retry: false) == nil else { return }
            inserted = confirmationFailure(text, in: pasteStart.focus.field, at: start) == nil
        }
        let status = await delivery.deliver(expectedClipboard: expected, current: { canWrite() },
            targetStatus: {
                if pasteStart != nil {
                    // A final focus retry could outlive the selection we just checked.
                    return preparedTargetFailure()
                }
                // Capture before a lazy clipboard snapshot. An unsupported
                // selection can be rechecked, a timed-out lookup cannot.
                let (focus, failure) = target.directInsertionFocus(using: access, allowWindow: allowWindowOnlyPaste)
                guard let focus else { return .init(failure ?? .fieldUnverified) }
                guard let point = selection(in: focus) else {
                    onFailure(.selectionUnavailable)
                    return .fieldUnverified
                }
                pasteStart = (focus, point, point.range.map { insertionStart(focus.field, $0) })
                return nil
            }, clipboardVersion: { clipboard.changeCount },
            prepare: {
                guard let snapshot = clipboard.snapshot() else { onFailure(.clipboardSnapshotFailed); return nil }
                saved = snapshot
                // Lazy pasteboard providers can block while another process copies.
                // Abort BEFORE replacing a newer value, not only before Cmd-V.
                if returned, preparedTargetFailure() != nil { return nil }
                guard canWrite() else { onFailure(.superseded); return nil }
                guard beforeDeadline() else { onFailure(.returnWindowExpired); return nil }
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
                guard canSend() else { return false }
                return sendCommandV?() ?? postCommandV(to: target.processID)
            }, restore: { clipboard.restore(saved) },
            wait: {
                // Always send first. History work overlaps the clipboard hold
                // and a paste stays pending until the edit is observed.
                let sentAt = ContinuousClock.now
                if !keepOnClipboard { onExtendedWait() }
                onWait(false)
                if let wait {
                    await wait()
                    checkPaste()
                } else {
                    // Do not shorten the hold on cancellation or the first
                    // read. A clipboard manager can beat the actual editor.
                    await Task { @MainActor in
                        let deadline = sentAt.advanced(by: .seconds(2))
                        while true {
                            checkPaste()
                            if keepOnClipboard && inserted { break }
                            guard ContinuousClock.now < deadline, clipboard.changeCount == writtenVersion, allowClipboard() else { break }
                            // Observe the edit before continued typing moves the
                            // caret. Never send again or shorten the clipboard hold.
                            let now = ContinuousClock.now
                            let observing = pasteStart?.start != nil && !inserted && now < sentAt.advanced(by: observationWindow)
                            let next = now.advanced(by: observing ? observationStep : .milliseconds(250))
                            try? await Task.sleep(until: min(next, deadline), clock: .continuous)
                        }
                    }.value
                }
            }, keepOnClipboard: keepOnClipboard, shouldKeep: shouldKeep, onCopy: onCopy, onFailure: onFailure)
        guard status == .pasteDispatched else { return status }
        if didProvideText?() == false { onFailure(.clipboardUnread); return .pasteUnconfirmed }
        if !inserted { onFailure(.pasteUnverified); return .pasteUnconfirmed }
        return status
    }

    private static func insert(_ text: String, into target: DictationDestination, access: DestinationAccess,
                               isCurrent: () -> Bool, canSend: () -> Bool, postTextEvent: (CGEvent, pid_t) -> Void,
                               onWait: (Bool) -> Void, onFailure: (PasteFailureDetail) -> Void) async -> DeliveryStatus {
        guard isCurrent() else { return .copyAvailable }
        let (focus, failure) = target.directInsertionFocus(using: access)
        guard let focus else { return .init(failure ?? .fieldUnverified) }
        let field = focus.field
        guard let point = selection(in: focus) else {
            onFailure(.selectionUnavailable)
            return .fieldUnverified
        }
        let start = point.range.map { insertionStart(field, $0) }
        guard (start ?? 0) <= Int.max - text.utf16.count else { return .fieldUnverified }
        // Choose one method before input. Web editors can claim AX write
        // success while ignoring the edit. Use one Unicode payload in every
        // compatible editor, even if AXSelectedText isn't writable. Line
        // breaks require a literal replacement, never a Return key event.
        // AppKit interprets some private-use characters as function keys.
        // Restrict keyboard events to text, even for arbitrary snippets.
        guard !text.unicodeScalars.contains(where: {
            ($0.properties.generalCategory == .control && $0 != "\n" && $0 != "\r")
                || (NSUpArrowFunctionKey...NSModeSwitchFunctionKey).contains(Int($0.value))
        }) else { onFailure(.textEventUnsupported); return .fieldUnverified }
        let multiline = text.contains(where: \.isNewline)
        let events = multiline ? nil : textEvents(text)
        if multiline {
            var writable = DarwinBoolean(false)
            guard start != nil, focus.role == "AXTextArea",
                  AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &writable) == .success,
                  writable.boolValue else {
                onFailure(.directInputUnsupported)
                return .fieldUnverified
            }
        } else if events == nil { onFailure(.textEventUnsupported); return .fieldUnverified }

        let (current, currentFailure) = target.directInsertionFocus(using: access)
        guard let current, current.sameIdentity(as: focus) else { return .init(currentFailure ?? .targetChanged) }
        guard let checked = selection(in: current) else { onFailure(.selectionUnavailable); return .fieldUnverified }
        guard checked == point, isCurrent(), target.matchesApplication(using: access) else { return .targetChanged }
        // The final selection read can block long enough for another field
        // in this process to receive focus. Never retry this last check.
        if let failure = target.deliveryFailure(using: access, retry: false) { return .init(failure) }
        guard canSend() else { return .copyAvailable }

        if let (down, up) = events {
            postTextEvent(down, target.processID)
            postTextEvent(up, target.processID)
        } else {
            let result = AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString)
            if result == .cannotComplete { onFailure(.writeTimedOut); return .pasteUnconfirmed }
            guard result == .success else { onFailure(.writeRejected); return .fieldUnverified }
        }

        // Both input methods may update AX asynchronously. Only observe
        // the original editor. Never retry an uncertain write.
        guard let start else { onFailure(.selectionUnavailable); return .pasteUnconfirmed }
        let deadline = ContinuousClock.now.advanced(by: observationWindow)
        var issue: PasteFailureDetail?
        while isCurrent() && !Task.isCancelled {
            guard target.deliveryFailure(using: access, retry: false) == nil else {
                issue = .focusLostAfterInput
                break
            }
            guard let failure = confirmationFailure(text, in: field, at: start) else { return .pasteDispatched }
            if issue == nil { onWait(false) }
            issue = failure
            guard ContinuousClock.now < deadline else { break }
            do { try await Task.sleep(for: observationStep) }
            catch { break }
        }
        onFailure(issue ?? .superseded)
        return .pasteUnconfirmed
    }

    // Some empty web composers expose a zero-width marker and
    // newline. The first edit removes both. Normalize only this exact initial
    // state, never search an existing draft for a matching substring.
    private static func insertionStart(_ field: AXUIElement, _ selection: NSRange) -> Int {
        guard selection == NSRange(location: 1, length: 0) else { return selection.location }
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
        guard !overflow, let caret = readSelection(field)?.range else { return .selectionUnavailable }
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

    private enum Selection: Equatable {
        case known(NSRange), unsupported
        var range: NSRange? {
            if case .known(let range) = self { return range }
            return nil
        }
    }
    private static func selection(in focus: DestinationFocus) -> Selection? {
        focus.windowOnly ? .unsupported : readSelection(focus.field)
    }
    private static func readSelection(_ field: AXUIElement) -> Selection? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, &value)
        if result == .attributeUnsupported || result == .noValue { return .unsupported }
        guard result == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range),
              range.location >= 0, range.length >= 0, range.location < NSNotFound - range.length else { return nil }
        return .known(NSRange(location: range.location, length: range.length))
    }

    private static func postCommandV(to pid: pid_t) -> Bool {
        guard AXIsProcessTrusted(), let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false) else { return false }
        down.flags = .maskCommand; up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }
}
