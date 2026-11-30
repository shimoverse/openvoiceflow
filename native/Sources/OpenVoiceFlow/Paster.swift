import AppKit
import ApplicationServices
import CoreGraphics

enum DeliveryStatus: Equatable { case pasteDispatched, copyAvailable, targetChanged }

/// Owns the final serialized transaction; tests inject clipboard/focus boundaries.
@MainActor final class SafeDelivery {
    private var busy = false
    func deliver(expectedClipboard: Int, current: () -> Bool, targetMatches: () -> Bool,
                 clipboardVersion: () -> Int, prepare: () -> Int?, dispatch: () -> Bool,
                 restore: () -> Void, wait: () async -> Void) async -> DeliveryStatus {
        guard !busy, current() else { return .copyAvailable }
        guard targetMatches() else { return .targetChanged }
        guard clipboardVersion() == expectedClipboard else { return .copyAvailable }
        busy = true
        defer { busy = false }
        guard let ownership = prepare() else { return .copyAvailable }
        guard targetMatches(), current(), clipboardVersion() == ownership else {
            if clipboardVersion() == ownership { restore() }
            return .targetChanged
        }
        guard dispatch() else {
            if clipboardVersion() == ownership { restore() }
            return .copyAvailable
        }
        await wait()
        if clipboardVersion() == ownership { restore() }
        return .pasteDispatched
    }
}

struct PasteboardWriteResult { let written: Bool; let ownership: Int }

@MainActor protocol DictationPasteboard {
    var changeCount: Int { get }
    func snapshot() -> [[NSPasteboard.PasteboardType: Data]]
    func replace(with text: String) -> PasteboardWriteResult
    func restore(_ saved: [[NSPasteboard.PasteboardType: Data]])
}

@MainActor private struct SystemDictationPasteboard: DictationPasteboard {
    var changeCount: Int { NSPasteboard.general.changeCount }
    func snapshot() -> [[NSPasteboard.PasteboardType: Data]] {
        (NSPasteboard.general.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type, $0) } })
        }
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
    static func deliver(_ text: String, to target: DictationDestination,
                        isCurrent: () -> Bool, access: DestinationAccess = .live,
                        clipboard: DictationPasteboard? = nil,
                        sendCommandV: (() -> Bool)? = nil,
                        wait: (() async -> Void)? = nil) async -> DeliveryStatus {
        let clipboard = clipboard ?? SystemDictationPasteboard()
        var saved: [[NSPasteboard.PasteboardType: Data]] = []
        return await delivery.deliver(expectedClipboard: target.clipboardVersion, current: isCurrent,
            targetMatches: { target.matchesFocusedField(using: access) }, clipboardVersion: { clipboard.changeCount },
            prepare: {
                saved = clipboard.snapshot()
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
            })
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
