#!/usr/bin/env python3
"""Actual Settings codec/controller preference observer; injected AX, no user data."""
# Embedded Swift/source assertions retain their formatting.
# ruff: noqa: E501
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCES = ROOT / "native/Sources/OpenVoiceFlow"
SCRATCH = ROOT / ".build/vscode-preparation-contract"
SCRATCH.mkdir(parents=True, exist_ok=True)


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


dashboard = (SOURCES / "DashboardView.swift").read_text()
assert 'settingsToggle("Prepare VS Code accessibility", isOn: bind(\\.prepareVSCodeAccessibility))' in dashboard
for disclosure in ("Off by default", "for automatic paste", "Paste automatically is on",
                   "Requires existing Accessibility permission", "grants no new permission",
                   "May increase VS Code resource use until VS Code exits", "other assistive software"):
    assert disclosure in dashboard, disclosure
binding = declaration(dashboard, "private func bind<V>")
assert "controller.settings[keyPath: keyPath] = $0; controller.settings.save()" in binding

controller = (SOURCES / "AppController.swift").read_text()
observer = declaration(controller, "var settings: Settings {")
initializer = declaration(controller, "init(settings: Settings = .load())")
startup = "electronAccessibility.setEnabled(settings.autoPaste && settings.prepareVSCodeAccessibility)"
assert startup in initializer
assert "oldValue.autoPaste != settings.autoPaste" in observer
assert "oldValue.prepareVSCodeAccessibility != settings.prepareVSCodeAccessibility" in observer

# Compile production Settings without unrelated model macros or live hotkey setup.
# Its enum dependencies and the controller observer are extracted, not duplicated.
dependencies = "import AppKit\n" + declaration((SOURCES / "HotkeyEngine.swift").read_text(), "enum Hotkey:")
dependencies += "\n" + declaration((SOURCES / "RewriteRouting.swift").read_text(), "enum RewriteMode:")
dependencies += "\nfinal class PreferenceController {\n"
dependencies += "let electronAccessibility: ElectronAccessibilityPrewarmer\n"
dependencies += """
var isRecording = false
final class HUD {
    var tail = "synthetic words"
    func updateLiveTail(_ text: String) { tail = text }
}
let hud = HUD()
""" + "\n"
dependencies += "var preserveActiveTakeDuringCloudTransition = false\nfunc invalidateDictation() {}\nfunc cancelPendingAutomaticPaste() {}\n"
dependencies += observer
dependencies += "\ninit(settings: Settings, warmer: ElectronAccessibilityPrewarmer) {\n"
dependencies += "self.settings = settings\nself.electronAccessibility = warmer\n" + startup + "\n}\n}\n"
(SCRATCH / "Dependencies.swift").write_text(dependencies)
(SCRATCH / "Probe.swift").write_text(r'''
import AppKit
@main struct Probe {
    static func main() throws {
        precondition(!Settings().prepareVSCodeAccessibility)
        for json in ["{}", #"{"autoPaste":true}"#, #"{"autoPaste":false}"#,
                     #"{"prepareVSCodeAccessibility":null}"#] {
            let old = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
            precondition(!old.prepareVSCodeAccessibility, "missing/null opt-in must stay off")
        }
        for paste in [false, true] {
            for prepare in [false, true] {
                var settings = Settings()
                settings.autoPaste = paste
                settings.prepareVSCodeAccessibility = prepare
                let data = try JSONEncoder().encode(settings)
                let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
                precondition(json["prepareVSCodeAccessibility"] as? Bool == prepare)
                let restored = try JSONDecoder().decode(Settings.self, from: data)
                precondition(restored == settings, "both explicit choices must survive persistence")
                var requests = 0
                var jobs: [() -> Void] = []
                let warmer = ElectronAccessibilityPrewarmer(access: .init(
                    frontmost: { .init(bundleID: "com.microsoft.VSCode", processID: 1234) },
                    trusted: { true }, request: { _ in requests += 1; return .success }),
                    notifications: NotificationCenter(), enqueue: { jobs.append($0) })
                let controller = PreferenceController(settings: restored, warmer: warmer)
                controller.isRecording = true
                controller.settings.echoInsertedText = false
                precondition(controller.hud.tail.isEmpty, "hiding the preview must clear live words immediately")
                controller.isRecording = false
                controller.settings.echoInsertedText = restored.echoInsertedText
                for job in jobs { job() }; jobs.removeAll()
                precondition(requests == (paste && prepare ? 1 : 0), "startup must require BOTH settings")
                _ = controller
            }
        }
        // Exercise each real didSet branch, including stale Off→On work.
        for key in [\Settings.autoPaste, \Settings.prepareVSCodeAccessibility] {
            var requests = 0
            var jobs: [() -> Void] = []
            let warmer = ElectronAccessibilityPrewarmer(access: .init(
                frontmost: { .init(bundleID: "com.microsoft.VSCode", processID: 2345) },
                trusted: { true }, request: { _ in requests += 1; return .success }),
                notifications: NotificationCenter(), enqueue: { jobs.append($0) })
            let controller = PreferenceController(settings: Settings(), warmer: warmer)
            precondition(jobs.isEmpty)
            controller.settings.prepareVSCodeAccessibility = true
            controller.settings[keyPath: key] = false
            for job in jobs { job() }; jobs.removeAll()
            precondition(requests == 0, "either switch off must cancel queued work")
            controller.settings[keyPath: key] = true
            controller.settings[keyPath: key] = false
            controller.settings[keyPath: key] = true
            jobs.removeFirst()()
            precondition(requests == 0, "an old generation must not revive after re-enable")
            for job in jobs { job() }; jobs.removeAll()
            precondition(requests == 1)
            controller.settings[keyPath: key] = false
            precondition(jobs.isEmpty && requests == 1, "off must never send a tree-disable request")
        }
        print("PASS: default-off codec, both choices round-trip, UI persistence/disclosures, actual startup/observer AND gate and both toggle races")
    }
}
''')
subprocess.run(["swiftc", str(SOURCES / "Settings.swift"),
                str(SOURCES / "DictationDestination.swift"),
                str(SOURCES / "ElectronAccessibilityPrewarmer.swift"),
                str(SCRATCH / "Dependencies.swift"), str(SCRATCH / "Probe.swift"),
                "-o", str(SCRATCH / "probe")], check=True)
subprocess.run([str(SCRATCH / "probe")], check=True)
