#!/usr/bin/env python3
"""Compile the actual pre-rewrite Settings decoder, never touching user files."""

# Embedded Swift fixtures preserve their source formatting; Python line length does not apply.
# ruff: noqa: E501

import os
import re
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[2]
temporary = tempfile.TemporaryDirectory(prefix="ovf-settings-downgrade-")
scratch = Path(temporary.name)
# Exact git-show copy, checked in so shallow CI checkouts need no history/network.
old = (root / "native/Tests/Fixtures/Settings-6fb2388.swift.fixture").read_text()
for name in ("Settings", "Backend", "Keychain"):
    old = re.sub(r"\b" + name + r"\b", "Old" + name, old)
(scratch / "OldSettings.swift").write_text(old)
(scratch / "Probe.swift").write_text(r"""
import Foundation
@main struct Probe {
    static func main() throws {
        precondition(Settings().backend == .none, "New installs must stay raw")
        precondition(!Settings().copyToClipboard, "New installs must default Copy off")
        let legacyCopy = try JSONDecoder().decode(Settings.self, from: Data(#"{"autoPaste":false}"#.utf8))
        precondition(!legacyCopy.copyToClipboard, "Older settings without consent must default Copy off")
        var paused = Settings()
        paused.backend = .none
        paused.pausedCloudBackend = .openai
        paused.pausedCloudReason = "insufficientCredits"
        paused.shareAnalytics = false
        let pausedData = try JSONEncoder().encode(paused)
        let restoredPaused = try JSONDecoder().decode(Settings.self, from: pausedData)
        precondition(restoredPaused == paused && restoredPaused.backend == .none,
                     "a failed cloud setup must remain off while retaining the provider and safe reason")
        let previousRelease = try JSONDecoder().decode(OldSettings.self, from: pausedData)
        precondition(previousRelease.backend == .none && !previousRelease.shareAnalytics,
                     "downgrading must never reactivate failed cloud cleanup or lose privacy opt-outs")
        let oldSaved = try JSONEncoder().encode(previousRelease)
        let afterDowngrade = try JSONDecoder().decode(Settings.self, from: oldSaved)
        precondition(afterDowngrade.backend == .none && !afterDowngrade.shareAnalytics,
                     "old release round trip must remain raw and private")
        var current = Settings()
        current.backend = .onDevice
        current.shareAnalytics = false
        current.autoPaste = false
        current.selectClipboardCopy(false)
        current.soundFeedback = false
        current.launchAtLogin = false
        current.loginItemMigrated = true
        current.whisperModel = "small"
        current.language = "hi"
        current.style = .formal
        current.didOnboard = true
        current.liveTranscript = false
        current.showInDock = false
        current.automaticUpdates = false
        current.echoInsertedText = false
        current.maxRecordingSeconds = 87
        current.cleanupModelOverride = "synthetic-model"
        current.firstUseDate = Date(timeIntervalSince1970: 1700000000)
        current.hotkeyLearnedAt = current.firstUseDate
        current.csatNextPromptAt = current.firstUseDate
        current.csatSubmittedAt = current.firstUseDate
        let encoded = try JSONEncoder().encode(current)
        let old: OldSettings
        do { old = try JSONDecoder().decode(OldSettings.self, from: encoded) }
        catch { print("FAIL: actual old Settings decoder rejects onDevice and resets all preferences, including analytics opt-out"); exit(1) }
        precondition(old.backend == .none && !old.shareAnalytics)
        let before = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        let after = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        for (key, value) in after where key != "backend" {
            precondition(NSDictionary(dictionary: [key:value]).isEqual(to: [key:before[key]!]), "Downgrade changed \(key)")
        }
        let roundTrip = try JSONDecoder().decode(Settings.self, from: encoded)
        precondition(roundTrip == current)
        precondition(!roundTrip.copyToClipboard, "Off must survive a settings round trip")
        // Old app's deliberate save strips unknown opt-in marker: upgrade stays raw.
        let savedByOld = try JSONEncoder().encode(old)
        let upgraded = try JSONDecoder().decode(Settings.self, from: savedByOld)
        precondition(upgraded.backend == .none && !upgraded.shareAnalytics)
        let prior = try JSONDecoder().decode(Settings.self, from: Data(#"{"backend":"onDevice","shareAnalytics":false}"#.utf8))
        precondition(prior.backend == .onDevice && !prior.shareAnalytics)
        for backend in Backend.allCases where backend != .onDevice {
            current.backend = backend
            let data = try JSONEncoder().encode(current)
            let decoded = try JSONDecoder().decode(OldSettings.self, from: data)
            precondition(decoded.backend.rawValue == backend.rawValue && !decoded.shareAnalytics)
            let restored = try JSONDecoder().decode(Settings.self, from: data)
            precondition(restored.backend == backend)
        }
        // Exercise the real load/save path, not JSONDecoder alone. Fail BEFORE
        // calling Settings.load if Foundation did not honor the disposable home.
        let home = URL(fileURLWithPath: ProcessInfo.processInfo.environment["OVF_FIXTURE_HOME"]!)
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        guard support.path.hasPrefix(home.path + "/") else {
            print("BLOCKED: Foundation ignored disposable HOME; real settings were NOT touched"); exit(2)
        }
        let directory = support.appendingPathComponent("OpenVoiceFlow")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("settings.json")
        current.save() // Make the off choice durable before an old build strips unknown JSON keys.
        let copyPreference = directory.appendingPathComponent("clipboard-copy-preference.json")
        try Data("true".utf8).write(to: copyPreference, options: .atomic)
        precondition(!Settings.load().copyToClipboard,
                     "A stale sidecar must not override an explicit off choice in settings.json")
        let healedCopyPreference = try Data(contentsOf: copyPreference)
        precondition(healedCopyPreference == Data("false".utf8),
                     "Loading an explicit off choice must repair the stale sidecar")
        try JSONEncoder().encode(old).write(to: file, options: .atomic)
        precondition(!Settings.load().copyToClipboard,
                     "An older build's save must not re-enable a clipboard privacy opt-out")
        current.backend = .onDevice
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as! [String:Any]
        legacy["backend"] = "onDevice"
        legacy.removeValue(forKey: "onDeviceRewrite")
        try JSONSerialization.data(withJSONObject: legacy).write(to: file, options: .atomic)
        let loaded = Settings.load()
        precondition(loaded.backend == .onDevice && !loaded.shareAnalytics &&
                     loaded.cleanupModelOverride == "synthetic-model",
                     "saved model override must survive Settings.load without changing privacy choices")
        let normalized = try Data(contentsOf: file)
        let downgraded: OldSettings
        do { downgraded = try JSONDecoder().decode(OldSettings.self, from: normalized) }
        catch { print("FAIL: Settings.load left legacy onDevice on disk; downgrade resets privacy preferences"); exit(1) }
        precondition(downgraded.backend == .none && !downgraded.shareAnalytics && !downgraded.autoPaste && downgraded.language == "hi")
        _ = Settings.load()
        let unchanged = try Data(contentsOf: file)
        precondition(unchanged == normalized, "normalized load must be idempotent")
        print("PASS: actual old decoder preserves fields/opt-out; real Settings.load atomically normalizes legacy file in disposable HOME")
    }
}
""")
sources = root / "native/Sources/OpenVoiceFlow"
# Settings needs the real enum declarations, not the unrelated rewrite runtime.
hotkey = (sources / "HotkeyEngine.swift").read_text().split("enum Hotkey:", 1)[1].split("\n}", 1)[0]
mode = (sources / "RewriteRouting.swift").read_text().split("enum RewriteMode:", 1)[1].split("\n}", 1)[0]
(scratch / "Types.swift").write_text("import ApplicationServices\nimport CoreGraphics\nenum Hotkey:" + hotkey + "\n}\nenum RewriteMode:" + mode + "\n}\n")
files = [sources / "Settings.swift", scratch / "Types.swift"]
subprocess.run(
    [
        "swiftc", "-module-cache-path", str(scratch / "modules"),
        *map(str, files),
        str(scratch / "OldSettings.swift"),
        str(scratch / "Probe.swift"),
        "-o",
        str(scratch / "probe"),
    ],
    check=True,
)
home = scratch / "home"
home.mkdir(parents=True, exist_ok=True)
env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), OVF_FIXTURE_HOME=str(home))
raise SystemExit(subprocess.run([str(scratch / "probe")], env=env).returncode)
