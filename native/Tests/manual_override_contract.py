#!/usr/bin/env python3
"""Execute actual controller override setter without saving user settings."""

# Embedded Swift fixtures preserve their source formatting; Python line length does not apply.
# ruff: noqa: E501

import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[2]
scratch = root / ".build/release-blockers/override"
scratch.mkdir(parents=True, exist_ok=True)
s = (root / "native/Sources/OpenVoiceFlow/AppController.swift").read_text()
start = s.index("func setRewriteMode(")
opening = s.index("{", start)
depth = 0
end = opening
for end in range(opening, len(s)):
    if s[end] == "{":
        depth += 1
    elif s[end] == "}":
        depth -= 1
        if depth == 0:
            break
method = s[start : end + 1]
fixture = r"""
import Foundation
enum RewriteMode { case automatic, aiPrompt, humanProse }
struct FixtureSettings {
    var rewriteMode = RewriteMode.automatic
    var appRewriteModes:[String:RewriteMode]=[:]
    var saves=0
    mutating func save() { saves+=1 }
}
enum FixtureUsageEvent { case settingsRewriteModeChanged }
final class AppController {
    func recordDiscovery(_ event: FixtureUsageEvent) {}
    var settings=FixtureSettings()
    __METHOD__
}
@main struct Probe {
    static func main() {
        let c=AppController()
        c.setRewriteMode(.aiPrompt,for:nil)
        guard c.settings.rewriteMode == .automatic && c.settings.saves==0 else {
            print("FAIL: unidentified current-app action silently changes GLOBAL rewrite mode"); exit(1)
        }
        c.setRewriteMode(.aiPrompt,for:"app.openvoiceflow")
        c.setRewriteMode(.aiPrompt,for:"")
        guard c.settings.appRewriteModes.isEmpty && c.settings.saves==0 else {
            print("FAIL: current-app override accepts OpenVoiceFlow or empty identity"); exit(1)
        }
        let capturedBrowser="com.apple.Safari"
        c.setRewriteMode(.aiPrompt,for:capturedBrowser)
        precondition(c.settings.appRewriteModes == [capturedBrowser:.aiPrompt] && c.settings.rewriteMode == .automatic)
        print("PASS: production override setter rejects unknown/self without global fallback; captured Safari applies only to Safari")
    }
}
""".replace("__METHOD__", method)
(scratch / "Probe.swift").write_text(fixture)
subprocess.run(["swiftc", "-parse-as-library", str(scratch / "Probe.swift"), "-o", str(scratch / "probe")], check=True)
raise SystemExit(subprocess.run([str(scratch / "probe")]).returncode)
