#!/usr/bin/env python3
"""Exercise Settings with a disposable Foundation Application Support directory."""
import os
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[2]
sources = root / "native/Sources/OpenVoiceFlow"
scratch_parent = Path.home() / ".hermes/cache/scratch"
scratch_parent.mkdir(parents=True, exist_ok=True)
with tempfile.TemporaryDirectory(prefix="ovf-settings-write-", dir=scratch_parent) as temporary:
    scratch = Path(temporary)
    hotkey = (sources / "HotkeyEngine.swift").read_text().split("enum Hotkey:", 1)[1].split("\n}", 1)[0]
    mode = (sources / "RewriteRouting.swift").read_text().split("enum RewriteMode:", 1)[1].split("\n}", 1)[0]
    (scratch / "Types.swift").write_text(
        "import ApplicationServices\nimport CoreGraphics\n"
        + "enum Hotkey:" + hotkey + "\n}\n"
        + "enum RewriteMode:" + mode + "\n}\n"
    )
    (scratch / "Probe.swift").write_text(r'''
import Foundation
@main struct Probe {
    static func main() throws {
        let home = URL(fileURLWithPath: ProcessInfo.processInfo.environment["OVF_FIXTURE_HOME"]!)
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        guard support.path.hasPrefix(home.path + "/") else {
            print("BLOCKED: Foundation ignored disposable home; user settings untouched")
            exit(2)
        }
        let directory = support.appendingPathComponent("OpenVoiceFlow")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("settings.json")
        precondition(Settings.load().isNewInstall)
        var settings = Settings()
        settings.shareAnalytics = true
        settings.language = "synthetic-language"
        settings.save()
        precondition(Settings.load().shareAnalytics)
        precondition(!Settings.load().isNewInstall)
        let before = try Data(contentsOf: file)
        // A write-denied app directory leaves a valid, readable settings file.
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        precondition(!FileManager.default.isWritableFile(atPath: directory.path), "fixture directory remains writable")
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }
        settings.shareAnalytics = false
        precondition(settings.save())
        precondition(!settings.save(requiringSettingsWrite: true), "Opt-out alone cannot confirm a model switch")
        let unchanged = try Data(contentsOf: file)
        precondition(unchanged == before, "fixture must block the primary settings write")
        let after = Settings.load()
        precondition(!after.shareAnalytics, "an OFF choice must not revive sharing on restart")
        precondition(after.language == "synthetic-language", "keep unrelated valid settings")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        let marker = support.appendingPathComponent("OpenVoiceFlow-analytics-opt-out")
        precondition(FileManager.default.fileExists(atPath: marker.path))
        try FileManager.default.removeItem(at: file)
        precondition(!Settings.load().shareAnalytics, "durable OFF marker must override missing settings")
        try before.write(to: file)
        try FileManager.default.removeItem(at: marker)
        try FileManager.default.createSymbolicLink(atPath: marker.path, withDestinationPath: "missing-synthetic-marker")
        precondition(!Settings.load().shareAnalytics, "dangling OFF marker must not authorize sharing")
        try FileManager.default.removeItem(at: marker)
        var reenabled = after
        reenabled.shareAnalytics = true
        precondition(reenabled.save(), "explicit ON should clear the durable revoke")
        precondition(Settings.load().shareAnalytics, "explicit ON must survive restart")
        // If no location can accept a write, do not claim durability.
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: support.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: support.path) }
        reenabled.shareAnalytics = false
        precondition(!reenabled.save(), "dual write failure must be reported to the UI")
        print("PASS: primary write failure durably revokes sharing; dual failure is reported")
    }
}
''')
    subprocess.run(["swiftc", "-module-cache-path", str(scratch / "modules"),
                    str(sources / "Settings.swift"), str(scratch / "Types.swift"),
                    str(scratch / "Probe.swift"), "-o", str(scratch / "probe")], check=True)
    home = scratch / "home"
    home.mkdir()
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), OVF_FIXTURE_HOME=str(home))
    raise SystemExit(subprocess.run([str(scratch / "probe")], env=env).returncode)
