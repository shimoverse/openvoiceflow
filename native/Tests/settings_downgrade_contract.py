#!/usr/bin/env python3
"""Compile the actual pre-rewrite Settings decoder, never touching user files."""
from pathlib import Path
import re
import subprocess
root = Path(__file__).resolve().parents[2]
scratch = root / '.build/release-blockers/settings'
scratch.mkdir(parents=True, exist_ok=True)
# Exact git-show copy, checked in so shallow CI checkouts need no history/network.
old = (root/'native/Tests/Fixtures/Settings-6fb2388.swift.fixture').read_text()
for name in ('Settings','Backend','Keychain'):
    old = re.sub(r'\b'+name+r'\b', 'Old'+name, old)
(scratch/'OldSettings.swift').write_text(old)
(scratch/'Probe.swift').write_text(r'''
import Foundation
@main struct Probe {
    static func main() throws {
        precondition(Settings().backend == .none, "New installs must stay raw")
        var current = Settings()
        current.backend = .onDevice
        current.shareAnalytics = false
        current.autoPaste = false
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
        print("PASS: actual old decoder preserves every existing field and analytics opt-out; new/old save cycles and all backends")
    }
}
''')
sources = root/'native/Sources/OpenVoiceFlow'
files=[sources/(n+'.swift') for n in ('Settings','HotkeyEngine','CleanupProvider','RewriteRouting','NativeRewrite','DictationDestination','DictationCapture')]
subprocess.run(['swiftc',*map(str,files),str(scratch/'OldSettings.swift'),str(scratch/'Probe.swift'),'-o',str(scratch/'probe')],check=True)
raise SystemExit(subprocess.run([str(scratch/'probe')]).returncode)
