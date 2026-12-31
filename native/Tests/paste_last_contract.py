"""Exercise production Paste last dictation with fake focus, paste and stores."""
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

import dictation_completion_contract as completion

# ruff: noqa: E501
sources = Path(__file__).resolve().parents[1] / "Sources/OpenVoiceFlow"
swift = completion.fixture.split("@main struct Probe {")[0]
swift = swift.replace("enum FixtureShortcut { case off, commandShiftV }", "")
swift = swift.replace("pasteShortcut=FixtureShortcut.off", "pasteShortcut=PasteShortcut.off")
swift += "\n" + completion.member("enum Hotkey:", source=(sources / "HotkeyEngine.swift").read_text())
swift += r"""
extension DictationDestination {
    static func captureEvent() -> Self { .init(appName:"New App",clipboardVersion: NSPasteboard.general.changeCount) }
    func captureFocusedFieldAtStart() -> Self { self }
    static var bindings = 0
    func validatedAtRelease() -> Self { Self.bindings += 1; return self }
}
"""
swift = swift.replace("import Foundation", "import Foundation\nimport Carbon.HIToolbox\nimport CoreGraphics", 1)
swift = swift.replace("    var lifecycle=DictationLifecycle()", """
    var lifecycle=DictationLifecycle()
    var isListening=true, isRecording=false, isWorking=false, replaying=false, privateMode=false
    func pressShortcut() { requestLastPaste() }
""" + "\n".join(completion.member(s) for s in ("private func requestLastPaste(", "private func pasteLast(", "func dismissPending(")))
swift = swift.replace("    static var result=DeliveryStatus.copyAvailable", """
    static var transfers = [String]()
    static var clipboardPermissions = [Bool]()
    static var result=DeliveryStatus.copyAvailable""")
swift = swift.replace("        onDelivery?()", """
        if target.appName == "New App" {
            precondition(!keepOnClipboard)
            precondition(isCurrent() && target.clipboardVersion == NSPasteboard.general.changeCount)
            transfers.append(text)
            clipboardPermissions.append(allowClipboard())
        }
        onDelivery?()""").replace("to:DictationDestination,isCurrent:", "to target:DictationDestination,isCurrent:")
swift += r"""
@main struct ShortcutTests {
    @MainActor static func main() async {
        precondition(PasteShortcut.off.modifiers == nil)
        precondition(PasteShortcut.commandShiftV.modifiers == UInt32(cmdKey | shiftKey))
        precondition(PasteShortcut.controlOptionV.modifiers == UInt32(controlKey | optionKey))
        precondition(!PasteShortcut.allCases.contains { $0.modifiers == UInt32(cmdKey) })
        precondition(PasteShortcut.commandShiftV.conflicts(with: .rightCommand))
        precondition(PasteShortcut.controlOptionV.conflicts(with: .leftOption))
        precondition(!PasteShortcut.commandShiftV.conflicts(with: .fn))
        let registration = PasteShortcutRegistration()
        var presses = 0
        registration.onPress = { presses += 1 }
        for down in [true, true, true, false, false, true, false] { registration.handle(pressed: down) }
        precondition(presses == 2)
        let c = AppController()
        c.pasteShortcut = .commandShiftV
        func replay() async {
            let before = DictationDestination.bindings
            c.pressShortcut()
            if c.replaying { precondition(DictationDestination.bindings == before + 1) }
            c.pressShortcut()
            while c.replaying { await Task.yield() }
        }
        await replay()
        precondition(Paster.transfers.isEmpty)
        Paster.result = .fieldUnverified
        let before = NSPasteboard.general.text
        let id = await c.probe("Final dictation")
        precondition(c.historyStore.rows == ["Final dictation"] && NSPasteboard.general.text == before)
        Paster.result = .targetChanged
        await replay()
        precondition(c.historyStore.rows == ["Final dictation"] && Paster.transfers == ["Final dictation"])
        c.isRecording = true
        await replay()
        c.isRecording = false
        c.isWorking = true
        await replay()
        c.isWorking = false
        c.isListening = false
        await replay()
        c.isListening = true
        precondition(Paster.transfers.count == 1)
        Paster.result = .pasteDispatched
        c.settings.copyToClipboard = true
        await replay()
        await replay()
        precondition(Paster.transfers == Array(repeating:"Final dictation",count:3))
        precondition(c.historyStore.rows == ["Final dictation"] && c.usageCounters.count == 1)
        precondition(c.discovery.filter { $0 == .pasteDispatched }.count == 2)
        precondition(!c.discovery.contains(.transcriptionCompleted) && !c.discovery.contains(.pasteUnconfirmed))
        precondition(NSPasteboard.general.text == before)
        c.dismissPending(id)
        await replay()
        precondition(Paster.transfers.count == 3)
        c.settings.copyToClipboard = false
        _ = await c.probe("Latest only")
        await replay()
        precondition(Paster.transfers.last == "Latest only" && c.historyStore.rows.count == 2)
        precondition(Paster.clipboardPermissions == [false, true, true, false])
        c.pressShortcut()
        c.pasteShortcut = .off
        while c.replaying { await Task.yield() }
        precondition(Paster.transfers.count == 4)
        c.pasteShortcut = .commandShiftV
        _ = c.lifecycle.begin()
        await replay()
        precondition(Paster.transfers.count == 4)
        _ = await c.probe("Unconfirmed replay")
        let beforeReplay = c.hud.notices
        Paster.result = .pasteUnconfirmed
        await replay()
        precondition(c.hud.notices == beforeReplay && c.discovery.last == .pasteUnconfirmed)
        print("PASS: shortcut isolation, latest-only replay, clipboard preservation and one History entry")
    }
}
"""
with TemporaryDirectory() as directory:
    path = Path(directory)
    (path / "Probe.swift").write_text(swift)
    subprocess.run(["swiftc", sources / "DictationLifecycle.swift", sources / "HUDPresentationPolicy.swift",
                    sources / "PasteShortcut.swift", path / "Probe.swift", "-o", path / "probe"], check=True)
    subprocess.run([path / "probe"], check=True)
