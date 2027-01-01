import AppKit
import Foundation

@main struct HotkeySnapshotContracts {
    @MainActor static func main() async {
        var front = "com.hnc.Discord"
        var settings = Settings()
        let engine = HotkeyEngine(hotkey: .fn, destinationCapture: {
            DictationDestination(bundleID: front, processID: 123, appName: "Synthetic", clipboardVersion: 7)
        })
        engine.captureConfiguration = { destination in
            DictationCapture(settings: settings, mode: RewriteRouting.resolve(bundleID: destination.bundleID, settings: settings), style: .default)
        }
        var presses = 0
        var releases = 0
        var captured: DictationDestination?
        var selected: DictationCapture?
        engine.onPress = { destination, config in presses += 1; captured = destination; selected = config }
        engine.onRelease = { _ in releases += 1 }
        let event = CGEvent(keyboardEventSource: nil, virtualKey: Hotkey.fn.keyCode, keyDown: true)!
        event.flags = .maskSecondaryFn
        engine.handle(type: .flagsChanged, event: event)
        engine.handle(type: .flagsChanged, event: event) // held/repeat cannot create a new take
        front = "com.apple.Notes"
        settings.backend = .onDevice
        // Allow queued production callback to run after the simulated switch.
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        precondition(presses == 1 && releases == 0)
        precondition(captured?.bundleID == "com.hnc.Discord")
        precondition(selected?.settings.backend == Backend.none && selected?.mode == .aiPrompt)
        precondition(captured?.matchesFocusedField() == false, "unverifiable event field must never paste")
        event.flags = []
        engine.handle(type: .flagsChanged, event: event)
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        precondition(releases == 1)
        let restarted = HotkeyEngine(hotkey: .fn, destinationCapture: {
            DictationDestination(bundleID: "com.hnc.Discord", processID: 123, appName: "Synthetic", clipboardVersion: 7)
        })
        var acceptedPresses = 0
        restarted.onPress = { _, _ in acceptedPresses += 1 }
        event.flags = .maskSecondaryFn
        restarted.handle(type: .flagsChanged, event: event)
        restarted.stop() // A queued press must not survive the old listener.
        restarted.handle(type: .flagsChanged, event: event) // New listener event before either callback drains.
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        precondition(acceptedPresses == 1, "stop/restart must discard the old press but deliver the new one")
        event.flags = []
        restarted.handle(type: .flagsChanged, event: event)
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        event.flags = .maskSecondaryFn
        restarted.handle(type: .flagsChanged, event: event)
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        precondition(acceptedPresses == 2, "later press after stopping must still be delivered")
        let sided = HotkeyEngine(hotkey: .rightCommand, destinationCapture: {
            DictationDestination(bundleID: nil, processID: 123, appName: "Synthetic", clipboardVersion: 7)
        })
        var sidedPresses = 0, sidedReleases = 0
        sided.onPress = { _, _ in sidedPresses += 1 }
        sided.onRelease = { _ in sidedReleases += 1 }
        func change(_ key: CGKeyCode, flags: CGEventFlags) {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true)!
            event.flags = flags
            sided.handle(type: .flagsChanged, event: event)
        }
        // Right held, left pressed, right released: aggregate Command remains set.
        change(Hotkey.rightCommand.keyCode, flags: .maskCommand)
        change(Hotkey.leftCommand.keyCode, flags: .maskCommand)
        change(Hotkey.rightCommand.keyCode, flags: .maskCommand)
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        precondition(sidedPresses == 1 && sidedReleases == 1, "selected side release must end the take with opposite side held")
        change(Hotkey.leftCommand.keyCode, flags: [])
        change(Hotkey.rightCommand.keyCode, flags: .maskCommand)
        change(Hotkey.leftCommand.keyCode, flags: .maskCommand)
        change(Hotkey.leftCommand.keyCode, flags: [])
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        precondition(sidedPresses == 2 && sidedReleases == 1, "unrelated modifier release must not stop recording")
        change(Hotkey.rightCommand.keyCode, flags: [])
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        precondition(sidedReleases == 2)
        sided.stop()
        change(Hotkey.rightCommand.keyCode, flags: .maskCommand)
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        precondition(sidedPresses == 3, "tap reset must permit a new side-specific press")
        change(Hotkey.rightCommand.keyCode, flags: [])
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        precondition(sidedReleases == 3)
        event.flags = .maskSecondaryFn
        engine.handle(type: .flagsChanged, event: event)
        engine.handle(type: .tapDisabledByTimeout, event: event)
        engine.handle(type: .tapDisabledByUserInput, event: event)
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        precondition(presses == 2 && releases == 2, "an interrupted listener must end the active take exactly once")
        print("PASS: Fn hold/release debounce, event-to-main app switch, immutable backend/mode, unverified field fails closed")
    }
}
