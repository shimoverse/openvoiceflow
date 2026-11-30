import AppKit
import ApplicationServices
import CoreGraphics

enum DeliveryStatus: Equatable { case pasteDispatched, copyAvailable, targetChanged }

/// Owns the final serialized transaction; tests inject clipboard/focus boundaries.
@MainActor final class SafeDelivery {
    private var busy = false
    func deliver(expectedClipboard: Int, current: () -> Bool, targetMatches: () -> Bool,
                 clipboardVersion: () -> Int, prepare: () -> Int, dispatch: () -> Bool,
                 restore: () -> Void, wait: () async -> Void) async -> DeliveryStatus {
        guard !busy, current() else { return .copyAvailable }
        guard targetMatches() else { return .targetChanged }
        guard clipboardVersion() == expectedClipboard else { return .copyAvailable }
        busy = true
        defer { busy = false }
        let ownership = prepare()
        guard current(), targetMatches(), clipboardVersion() == ownership else {
            if clipboardVersion() == ownership { restore() }
            return .targetChanged
        }
        guard dispatch() else {
            if clipboardVersion() == ownership { restore() }
            return .copyAvailable
        }
        await wait()
        // Restore only our temporary contents, never a newer user copy.
        if clipboardVersion() == ownership { restore() }
        return .pasteDispatched
    }
}
@MainActor enum Paster {
    private static let delivery = SafeDelivery()
    static func deliver(_ text: String, to target: DictationDestination,
                        isCurrent: () -> Bool) async -> DeliveryStatus {
        let pb = NSPasteboard.general
        var saved: [[NSPasteboard.PasteboardType: Data]] = []
        return await delivery.deliver(expectedClipboard: target.clipboardVersion, current: isCurrent,
            targetMatches: { target.matchesFocusedField() }, clipboardVersion: { pb.changeCount },
            prepare: {
                saved = (pb.pasteboardItems ?? []).map { item in
                    Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type, $0) } })
                }
                pb.clearContents(); pb.setString(text, forType: .string)
                return pb.changeCount
            }, dispatch: {
                guard AXIsProcessTrusted(), let source = CGEventSource(stateID: .combinedSessionState),
                      let down = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false) else { return false }
                down.flags = .maskCommand; up.flags = .maskCommand
                down.post(tap: .cgAnnotatedSessionEventTap); up.post(tap: .cgAnnotatedSessionEventTap)
                return true
            }, restore: {
                pb.clearContents() // An originally empty clipboard is restored too.
                let items = saved.map { values -> NSPasteboardItem in
                    let item = NSPasteboardItem()
                    for (type, data) in values { item.setData(data, forType: type) }
                    return item
                }
                if !items.isEmpty { pb.writeObjects(items) }
            }, wait: { try? await Task.sleep(for: .milliseconds(250)) })
    }
}
