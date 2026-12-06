#!/usr/bin/env python3
"""Exercise real settings persistence using only synthetic, disposable files."""
# ruff: noqa: E501
import os
import re
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix="ovf-copy-settings-") as temporary:
    scratch = Path(temporary)
    old = (root / "native/Tests/Fixtures/Settings-6fb2388.swift.fixture").read_text()
    for name in ("Settings", "Backend", "Keychain"):
        old = re.sub(r"\b" + name + r"\b", "Old" + name, old)
    (scratch / "OldSettings.swift").write_text(old)
    (scratch / "Probe.swift").write_text(r'''
import Foundation
@main struct Probe {
    static func main() throws {
        let home = URL(fileURLWithPath: ProcessInfo.processInfo.environment["OVF_FIXTURE_HOME"]!)
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        guard support.path.hasPrefix(home.path + "/") else {
            print("BLOCKED: Foundation ignored disposable HOME; real settings were NOT touched"); exit(2)
        }
        let directory = support.appendingPathComponent("OpenVoiceFlow")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("settings.json")
        let legacyPreference = directory.appendingPathComponent("clipboard-copy-preference.json")
        var failures = 0
        func check(_ passed: Bool, _ label: String) {
            print("\(passed ? "PASS" : "FAIL"): \(label)")
            if !passed { failures += 1 }
        }
        check(!Settings().copyToClipboard, "new Settings defaults OFF")
        check(Settings().autoPaste, "new Settings keeps automatic paste ON")
        check(!Settings.load().copyToClipboard, "blank install loads OFF")
        try Data(#"{"copyToClipboard":true,"autoPaste":false,"shareAnalytics":false}"#.utf8).write(to: file)
        try Data("true".utf8).write(to: legacyPreference)
        let migrated = Settings.load()
        check(!migrated.copyToClipboard, "legacy JSON true and Boolean sidecar true are not consent")
        check(!migrated.autoPaste && !migrated.shareAnalytics, "migration preserves unrelated choices")
        migrated.save()
        check(!Settings.load().copyToClipboard, "unrelated save cannot create opt-in")
        let old = try JSONDecoder().decode(OldSettings.self, from: Data(contentsOf: file))
        try JSONEncoder().encode(old).write(to: file)
        try Data("true".utf8).write(to: legacyPreference)
        check(!Settings.load().copyToClipboard, "old decoder drops unknown keys without enabling Copy")

        let choiceFile = directory.appendingPathComponent("clipboard-copy-choice.json")
        func reset() throws {
            for url in [file, legacyPreference, choiceFile] {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            }
        }
        func optIn() throws -> Data {
            try reset()
            var settings = Settings()
            settings.autoPaste = false
            settings.shareAnalytics = false
            settings.selectClipboardCopy(true)
            settings.save()
            return try Data(contentsOf: choiceFile)
        }
        func oldSave(defaultOn: Bool) throws {
            let old = try JSONDecoder().decode(OldSettings.self, from: Data(contentsOf: file))
            let bytes = try JSONEncoder().encode(old)
            // The actual old decoder drops unknown keys. The later default-on
            // releases additionally autosave this Boolean and legacy sidecar.
            var json = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
            if defaultOn { json["copyToClipboard"] = true }
            try JSONSerialization.data(withJSONObject: json).write(to: file)
            if defaultOn { try Data("true".utf8).write(to: legacyPreference) }
        }
        for legacy in ["{}", #"{"copyToClipboard":true}"#, #"{"copyToClipboard":false}"#] {
            try reset()
            try Data(legacy.utf8).write(to: file)
            check(!Settings.load().copyToClipboard, "legacy JSON without any sidecar stays OFF: \(legacy)")
        }
        _ = try optIn()
        check(Settings.load().copyToClipboard, "explicit UI ON survives restart")
        var unrelated = Settings.load()
        unrelated.soundFeedback = false
        unrelated.save()
        check(Settings.load().copyToClipboard, "unrelated save preserves explicit ON")
        try oldSave(defaultOn: false)
        check(!Settings.load().copyToClipboard, "older decoder erases opt-in rather than reopening stale consent")
        _ = try optIn()
        try oldSave(defaultOn: true)
        check(!Settings.load().copyToClipboard, "old default-on autosave cannot preserve opt-in without choice ID")
        let staleOnChoice = try optIn()
        var disabled = Settings.load()
        disabled.selectClipboardCopy(false)
        disabled.save()
        try staleOnChoice.write(to: choiceFile) // Simulate an OFF marker write that failed.
        try oldSave(defaultOn: true)
        check(!Settings.load().copyToClipboard, "stale ON marker cannot reenable after failed OFF write and downgrade")
        disabled.save()
        check(!Settings.load().copyToClipboard, "explicit UI OFF survives restart")
        try oldSave(defaultOn: true)
        check(!Settings.load().copyToClipboard, "durable OFF defeats old autosaved JSON and Boolean true")
        disabled = Settings.load()
        disabled.selectClipboardCopy(true)
        disabled.save()
        check(Settings.load().copyToClipboard, "new explicit UI ON can replace durable OFF")

        for contents in ["false", "true", "{broken", #"{"version":2,"enabled":true,"id":"00000000-0000-0000-0000-000000000001"}"#,
                         #"{"version":1,"enabled":true}"#] {
            _ = try optIn()
            try Data(contents.utf8).write(to: choiceFile)
            check(!Settings.load().copyToClipboard, "invalid or unsupported durable marker fails closed: \(contents)")
        }
        for contents in ["false", "{broken"] {
            _ = try optIn()
            try Data(contents.utf8).write(to: legacyPreference)
            check(!Settings.load().copyToClipboard, "legacy OFF or corrupt sidecar defeats ON: \(contents)")
        }
        _ = try optIn()
        try FileManager.default.removeItem(at: choiceFile)
        check(!Settings.load().copyToClipboard, "JSON marker and legacy true without durable marker are not consent")
        for value: Any in [1, 0, "true", NSNull()] {
            _ = try optIn()
            var malformed = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
            malformed["copyToClipboard"] = value
            try JSONSerialization.data(withJSONObject: malformed).write(to: file)
            check(!Settings.load().copyToClipboard, "non-Boolean JSON Copy preference fails closed: \(value)")
        }
        _ = try optIn()
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        json["clipboardCopyChoiceID"] = UUID().uuidString
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        check(!Settings.load().copyToClipboard, "mismatched JSON and durable choice IDs fail closed")
        _ = try optIn()
        json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        json["clipboardCopyChoiceID"] = "invalid"
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        check(!Settings.load().copyToClipboard, "malformed JSON marker fails closed")
        _ = try optIn()
        json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        json["copyToClipboard"] = false
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        check(!Settings.load().copyToClipboard, "JSON OFF defeats valid durable ON")
        try oldSave(defaultOn: true)
        check(!Settings.load().copyToClipboard, "observed JSON OFF permanently revokes ON before downgrade")
        _ = try optIn()
        try Data("{broken".utf8).write(to: file)
        check(!Settings.load().copyToClipboard, "corrupt settings never load stale ON")
        let failedLoad = Settings.load()
        check(!failedLoad.shareAnalytics && failedLoad.settingsLoadFailed,
              "corrupt settings fail closed for analytics and expose failure")
        failedLoad.save()
        check(try Data(contentsOf: file) == Data("{broken".utf8),
              "saving failed load must not overwrite original settings bytes")
        try reset()
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let unreadable = Settings.load()
        check(unreadable.settingsLoadFailed && !unreadable.shareAnalytics,
              "unreadable settings path must fail closed, not appear absent")
        unreadable.save()
        check((try FileManager.default.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType) == .typeDirectory,
              "failed-load save preserves unreadable path")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: "missing-synthetic.json")
        let dangling = Settings.load()
        check(dangling.settingsLoadFailed && !dangling.shareAnalytics,
              "dangling settings link must fail closed")
        dangling.save()
        check(try FileManager.default.destinationOfSymbolicLink(atPath: file.path) == "missing-synthetic.json",
              "failed-load save preserves dangling link")
        try FileManager.default.removeItem(at: file)
        _ = try optIn()
        try FileManager.default.removeItem(at: file)
        check(!Settings.load().copyToClipboard, "missing settings never load stale ON")
        try Data(#"{"copyToClipboard":true}"#.utf8).write(to: file)
        check(!Settings.load().copyToClipboard, "missing settings invalidates stale ON durably")
        try reset()
        try Data(#"{"copyToClipboard":false,"autoPaste":true}"#.utf8).write(to: file)
        let pasteOnly = Settings.load()
        check(!pasteOnly.copyToClipboard && pasteOnly.autoPaste, "Copy OFF leaves automatic paste enabled")
        let bytes = try Data(contentsOf: file)
        _ = Settings.load()
        check(try Data(contentsOf: file) == bytes, "normalized load is idempotent")

        if failures > 0 { print("FAIL: \(failures) clipboard settings checks"); exit(1) }
    }
}
''')
    sources = root / "native/Sources/OpenVoiceFlow"
    # Compile the actual Settings and its actual enum declarations only. No
    # unrelated model macros, hotkey hooks, Keychain calls or clipboard access.
    hotkey = (sources / "HotkeyEngine.swift").read_text().split("enum Hotkey:", 1)[1].split("\n}", 1)[0]
    mode = (sources / "RewriteRouting.swift").read_text().split("enum RewriteMode:", 1)[1].split("\n}", 1)[0]
    (scratch / "Types.swift").write_text("import ApplicationServices\nimport CoreGraphics\nenum Hotkey:" + hotkey + "\n}\nenum RewriteMode:" + mode + "\n}\n")
    names = ("Settings",)
    subprocess.run(["swiftc", "-module-cache-path", str(scratch / "modules"), *[str(sources / (n + ".swift")) for n in names], str(scratch / "Types.swift"), str(scratch / "OldSettings.swift"), str(scratch / "Probe.swift"), "-o", str(scratch / "probe")], check=True)
    home = scratch / "home"
    home.mkdir()
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), OVF_FIXTURE_HOME=str(home))
    raise SystemExit(subprocess.run([str(scratch / "probe")], env=env).returncode)
