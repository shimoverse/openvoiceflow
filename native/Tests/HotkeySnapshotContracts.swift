import AppKit
import Foundation

@main struct HotkeySnapshotContracts {
    @MainActor static func main() async {
        var front = "com.hnc.Discord"
        var settings = Settings()
        let engine = HotkeyEngine(hotkey: .fn, destinationCapture: {
            DictationDestination(bundleID: front, processID: 123, appName: "Synthetic", clipboardVersion: 7,
                window: nil, field: nil, eventBoundField: false)
        })
        engine.captureConfiguration = { destination in
            DictationCapture(settings: settings, mode: RewriteRouting.resolve(bundleID: destination.bundleID, settings: settings), style: .default)
        }
        var presses = 0
        var releases = 0
        var captured: DictationDestination?
        var selected: DictationCapture?
        engine.onPress = { destination, config in presses += 1; captured = destination; selected = config }
        engine.onRelease = { releases += 1 }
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
        print("PASS: Fn hold/release debounce, event-to-main app switch, immutable backend/mode, unverified field fails closed")
    }
}
