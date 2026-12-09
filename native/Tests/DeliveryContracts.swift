import Foundation

@main struct DeliveryContracts {
    static func main() async {
        var clipboard = 7
        var sent = 0
        var restored = 0
        var current = true
        var focused = true
        let engine = SafeDelivery()
        func deliver(_ expected: Int = 7) async -> DeliveryStatus {
            await engine.deliver(expectedClipboard: expected, current: { current }, targetStatus: { focused ? nil : .targetChanged },
                clipboardVersion: { clipboard }, prepare: { clipboard += 1; return clipboard },
                dispatch: { sent += 1; return true }, restore: { restored += 1 },
                wait: { clipboard += 1 })
        }
        current = false
        let result0 = await deliver()
        precondition(result0 == .copyAvailable)
        precondition(clipboard == 7 && sent == 0)
        current = true; focused = false
        let result1 = await deliver()
        precondition(result1 == .targetChanged)
        focused = true
        let result2 = await deliver(6)
        precondition(result2 == .copyAvailable)
        precondition(clipboard == 7 && sent == 0)
        let result3 = await deliver()
        precondition(result3 == .pasteDispatched)
        precondition(sent == 1 && restored == 0, "newer clipboard must never be overwritten by delayed restore")
        let finalRace = await engine.deliver(expectedClipboard: clipboard, current: { true }, targetStatus: { focused ? nil : .targetChanged }, clipboardVersion: { clipboard }, prepare: { clipboard += 1; focused = false; return clipboard }, dispatch: { sent += 1; return true }, restore: { restored += 1 }, wait: {})
        precondition(finalRace == .targetChanged && sent == 1 && restored == 1)
        focused = true
        let failedCommand = await engine.deliver(expectedClipboard: clipboard, current: { true }, targetStatus: { nil }, clipboardVersion: { clipboard }, prepare: { clipboard += 1; return clipboard }, dispatch: { false }, restore: { restored += 1 }, wait: {})
        precondition(failedCommand == .copyAvailable && sent == 1 && restored == 2,
            "a failed Cmd-V dispatch must never be reported as paste dispatched")
        var checks = 0
        var copied = 0
        let recovery = await engine.deliver(expectedClipboard: clipboard, current: { true }, targetStatus: {
            checks += 1
            return checks == 2 ? .fieldUnverified : nil
        }, clipboardVersion: { clipboard }, prepare: { clipboard += 1; return clipboard },
            dispatch: { sent += 1; return true }, restore: { restored += 1 }, wait: {},
            keepOnUnverified: true, onCopy: { copied += 1 })
        precondition(recovery == .fieldUnverified && copied == 1 && sent == 1 && restored == 2,
            "editor unverified after temporary clipboard write must retain its owned result, not restore it")
        current = true
        checks = 0
        let lateCancellation = await engine.deliver(expectedClipboard: clipboard, current: { current }, targetStatus: {
            checks += 1
            if checks == 2 { current = false }
            return nil
        }, clipboardVersion: { clipboard }, prepare: { clipboard += 1; return clipboard }, dispatch: { sent += 1; return true }, restore: {}, wait: {})
        guard lateCancellation != .pasteDispatched && sent == 1 else {
            print("FAIL: cancellation during final focus query still dispatches stale paste"); exit(1)
        }
        print("PASS: stale operation, target change, newer clipboard, failed dispatch, final focus/cancellation races, ownership-guarded restore")
    }
    static func awaitResultIs(_ a: DeliveryStatus, _ b: DeliveryStatus) -> Bool { a == b }
}
