import AppKit
import ApplicationServices
import CoreGraphics

enum DeliveryStatus: Equatable {
    case pasteDispatched, copyAvailable, targetChanged, fieldUnverified, unsafeField, accessibilityMissing

    init(_ failure: DestinationFailure) {
        switch failure {
        case .targetChanged: self = .targetChanged
        case .fieldUnverified: self = .fieldUnverified
        case .unsafeField: self = .unsafeField
        case .accessibilityMissing: self = .accessibilityMissing
        }
    }
}

/// Owns the final serialized transaction; tests inject clipboard/focus boundaries.
@MainActor final class SafeDelivery {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    // A new hold may begin during the preceding app's clipboard read.
    // Wait for its restore, then recheck the new take, target and clipboard.
    func waitForIdle() async {
        while busy {
            await withCheckedContinuation { waiters.append($0) }
        }
    }
    func deliver(expectedClipboard: Int, current: () -> Bool, targetStatus: () -> DeliveryStatus?,
                 clipboardVersion: () -> Int, prepare: () -> Int?, dispatch: () -> Bool,
                 restore: () -> Void, wait: () async -> Void,
                 keepOnClipboard: Bool = false, shouldKeep: () -> Bool = { true },
                 onCopy: () -> Void = {}) async -> DeliveryStatus {
        guard !busy, current() else { return .copyAvailable }
        if let failure = targetStatus() { return failure }
        guard clipboardVersion() == expectedClipboard else { return .copyAvailable }
        busy = true
        defer {
            busy = false
            let ready = waiters
            waiters.removeAll()
            for waiter in ready { waiter.resume() }
        }
        guard let ownership = prepare() else { return .copyAvailable }
        let failure = targetStatus()
        guard failure == nil, current(), clipboardVersion() == ownership else {
            if clipboardVersion() == ownership {
                if current() && keepOnClipboard && shouldKeep() { onCopy() }
                else { restore() }
            }
            return failure ?? .targetChanged
        }
        guard dispatch() else {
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

struct PasteboardWriteResult { let written: Bool; let ownership: Int }

@MainActor protocol DictationPasteboard {
    var changeCount: Int { get }
    func expectedVersion(for captured: Int) -> Int
    func snapshot() -> [[NSPasteboard.PasteboardType: Data]]?
    func replace(with text: String) -> PasteboardWriteResult
    func restore(_ saved: [[NSPasteboard.PasteboardType: Data]])
}

extension DictationPasteboard {
    func expectedVersion(for captured: Int) -> Int { captured }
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

@MainActor enum Paster {
    private static let delivery = SafeDelivery()
    private static let temporaryClipboard = SystemDictationPasteboard()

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
    static func deliver(_ text: String, to target: DictationDestination,
                        isCurrent: () -> Bool, access: DestinationAccess = .live,
                        clipboard: DictationPasteboard? = nil,
                        keepOnClipboard: Bool = false, shouldKeep: () -> Bool = { true },
                        onCopy: () -> Void = {},
                        sendCommandV: (() -> Bool)? = nil,
                        wait: (() async -> Void)? = nil) async -> DeliveryStatus {
        let clipboard = clipboard ?? temporaryClipboard
        await delivery.waitForIdle()
        let expected = clipboard.expectedVersion(for: target.clipboardVersion)
        var saved: [[NSPasteboard.PasteboardType: Data]] = []
        return await delivery.deliver(expectedClipboard: expected, current: isCurrent,
            targetStatus: { target.deliveryFailure(using: access).map(DeliveryStatus.init) }, clipboardVersion: { clipboard.changeCount },
            prepare: {
                guard let snapshot = clipboard.snapshot() else { return nil }
                saved = snapshot
                // Lazy pasteboard providers can block while another process copies.
                // Abort BEFORE replacing a newer value, not only before Cmd-V.
                guard isCurrent(), clipboard.changeCount == expected else { return nil }
                let write = clipboard.replace(with: text)
                guard write.written else {
                    if clipboard.changeCount == write.ownership { clipboard.restore(saved) }
                    return nil
                }
                return write.ownership
            }, dispatch: {
                (sendCommandV ?? postCommandV)()
            }, restore: { clipboard.restore(saved) },
            wait: {
                if let wait { await wait() }
                else {
                    // Cmd-V is already posted. Cancellation must not shorten the
                    // target's clipboard-read window and paste the restored data.
                    // ChatGPT can handle its first paste after the ordinary 250 ms
                    // window. Give it one full minimum hold after dispatch. Never
                    // re-send Command-V: the receiving app may already have pasted.
                    let delay = target.bundleID == "com.openai.codex" ? 500 : 250
                    await Task.detached { try? await Task.sleep(for: .milliseconds(delay)) }.value
                }
            }, keepOnClipboard: keepOnClipboard, shouldKeep: shouldKeep, onCopy: onCopy)
    }
    private static func postCommandV() -> Bool {
        guard AXIsProcessTrusted(), let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false) else { return false }
        down.flags = .maskCommand; up.flags = .maskCommand
        down.post(tap: .cgAnnotatedSessionEventTap); up.post(tap: .cgAnnotatedSessionEventTap)
        return true
    }
}
