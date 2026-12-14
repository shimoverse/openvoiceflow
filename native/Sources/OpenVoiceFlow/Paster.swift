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
    func deliver(expectedClipboard: Int, current: () -> Bool, targetStatus: () -> DeliveryStatus?,
                 clipboardVersion: () -> Int, prepare: () -> Int?, dispatch: () -> Bool,
                 restore: () -> Void, wait: () async -> Void,
                 keepOnClipboard: Bool = false, shouldKeep: () -> Bool = { true },
                 keepOnUnverified: Bool = false, shouldKeepUnverified: () -> Bool = { true },
                 onCopy: () -> Void = {}) async -> DeliveryStatus {
        guard !busy, current() else { return .copyAvailable }
        if let failure = targetStatus() { return failure }
        guard clipboardVersion() == expectedClipboard else { return .copyAvailable }
        busy = true
        defer { busy = false }
        guard let ownership = prepare() else { return .copyAvailable }
        let failure = targetStatus()
        guard failure == nil, current(), clipboardVersion() == ownership else {
            if clipboardVersion() == ownership {
                if current() && ((keepOnClipboard && shouldKeep()) ||
                    (failure == .fieldUnverified && keepOnUnverified && shouldKeepUnverified())) { onCopy() }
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
    func snapshot() -> [[NSPasteboard.PasteboardType: Data]]?
    func replace(with text: String) -> PasteboardWriteResult
    func restore(_ saved: [[NSPasteboard.PasteboardType: Data]])
}

@MainActor private struct SystemDictationPasteboard: DictationPasteboard {
    var changeCount: Int { NSPasteboard.general.changeCount }
    func snapshot() -> [[NSPasteboard.PasteboardType: Data]]? {
        var saved: [[NSPasteboard.PasteboardType: Data]] = []
        guard let items = NSPasteboard.general.pasteboardItems else {
            return NSPasteboard.general.types?.isEmpty == false ? nil : []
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
        let ownership = NSPasteboard.general.clearContents()
        return PasteboardWriteResult(written: NSPasteboard.general.setString(text, forType: .string), ownership: ownership)
    }
    func restore(_ saved: [[NSPasteboard.PasteboardType: Data]]) {
        NSPasteboard.general.clearContents()
        let items = saved.map { values -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in values { item.setData(data, forType: type) }
            return item
        }
        if !items.isEmpty { NSPasteboard.general.writeObjects(items) }
    }
}

@MainActor enum Paster {
    private static let delivery = SafeDelivery()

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
                        keepOnUnverified: Bool = false, shouldKeepUnverified: () -> Bool = { true },
                        onCopy: () -> Void = {},
                        sendCommandV: (() -> Bool)? = nil,
                        wait: (() async -> Void)? = nil) async -> DeliveryStatus {
        let clipboard = clipboard ?? SystemDictationPasteboard()
        var saved: [[NSPasteboard.PasteboardType: Data]] = []
        return await delivery.deliver(expectedClipboard: target.clipboardVersion, current: isCurrent,
            targetStatus: { target.deliveryFailure(using: access).map(DeliveryStatus.init) }, clipboardVersion: { clipboard.changeCount },
            prepare: {
                guard let snapshot = clipboard.snapshot() else { return nil }
                saved = snapshot
                // Lazy pasteboard providers can block while another process copies.
                // Abort BEFORE replacing a newer value, not only before Cmd-V.
                guard isCurrent(), clipboard.changeCount == target.clipboardVersion else { return nil }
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
                    await Task.detached { try? await Task.sleep(for: .milliseconds(250)) }.value
                }
            }, keepOnClipboard: keepOnClipboard, shouldKeep: shouldKeep,
            keepOnUnverified: keepOnUnverified, shouldKeepUnverified: shouldKeepUnverified, onCopy: onCopy)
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
