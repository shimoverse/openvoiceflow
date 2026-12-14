#!/usr/bin/env python3
"""Run the exact scheduled updater methods against a busy synthetic Sparkle session."""
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parents[1]
source = (root / "Sources/OpenVoiceFlow/Updater.swift").read_text()


def member(signature):
    start = source.index(signature)
    opening = source.index("{", start)
    depth = 0
    for end in range(opening, len(source)):
        if source[end] == "{":
            depth += 1
        elif source[end] == "}":
            depth -= 1
            if depth == 0:
                return source[start : end + 1]
    raise AssertionError(signature)


methods = "\n".join(member(signature) for signature in (
    "private func installPendingUpdateWhenIdle()", "private func resumeRelaunchWhenIdle()",
    "func runScheduledCheckIfDue(", "private func armScheduledCheck("))
# Isolate the persisted scheduled-check receipt; never touch the user's defaults.
methods = methods.replace("UserDefaults.standard", "defaults")
fixture = r'''import Foundation
final class FakeUpdater {
    var automaticallyChecksForUpdates = true
    var sessionInProgress = true
    var calls = 0
    func checkForUpdatesInBackground() {
        precondition(!sessionInProgress, "Sparkle session must not overlap")
        calls += 1
    }
}
final class FakeController { let updater = FakeUpdater() }
final class FakeStatus { var begins = 0; func begin() { begins += 1 } }
@MainActor final class Controller {
    static let lastScheduledCheckKey = "synthetic-scheduled-check"
    let suiteName = "ovf-updater-probe-\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suiteName)!
    let controller = FakeController()
    let status = FakeStatus()
    var loadedFreshAppcast = false
    var scheduledCheck: Timer?
    var busy = true
    func isBusy() -> Bool { busy }
    var pendingInstallRetry: Timer?
    var postponedRelaunchRetry: Timer?
    var pendingInstall: (() -> Void)?
    var postponedRelaunch: (() -> Void)?
    func checkInstall() { installPendingUpdateWhenIdle() }
    func checkRelaunch() { resumeRelaunchWhenIdle() }
    __METHODS__
}
@main struct Probe {
    @MainActor static func main() {
        let owner = Controller()
        defer { owner.scheduledCheck?.invalidate(); owner.defaults.removePersistentDomain(forName: owner.suiteName) }
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = UpdateSchedule.timeZone
        let now = pacific.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 16))!
        owner.runScheduledCheckIfDue(now: now)
        precondition(owner.controller.updater.calls == 0)
        guard let retry = owner.scheduledCheck?.fireDate else { fatalError("missing retry") }
        precondition(retry > now && retry < now.addingTimeInterval(120),
                     "busy session should retry today, not tomorrow")
        owner.controller.updater.sessionInProgress = false
        owner.runScheduledCheckIfDue(now: now.addingTimeInterval(30))
        precondition(owner.controller.updater.calls == 1, "idle session checks once")
        owner.runScheduledCheckIfDue(now: now.addingTimeInterval(45))
        precondition(owner.controller.updater.calls == 1, "completed due check is not duplicated")
        var installs = 0, relaunches = 0
        owner.pendingInstall = { installs += 1 }
        owner.postponedRelaunch = { relaunches += 1 }
        owner.checkInstall()
        owner.checkRelaunch()
        precondition(installs == 0 && relaunches == 0)
        precondition(owner.pendingInstallRetry != nil && owner.postponedRelaunchRetry != nil)
        owner.busy = false
        for _ in 0..<2 { owner.checkInstall(); owner.checkRelaunch() }
        precondition(installs == 1 && relaunches == 1)
        precondition(owner.pendingInstallRetry == nil && owner.postponedRelaunchRetry == nil)
        print("PASS: scheduled checks, automatic install and manual relaunch resume exactly once after active work")
    }
}
'''.replace("__METHODS__", methods)
with TemporaryDirectory() as folder:
    path = Path(folder) / "UpdaterProbe.swift"
    path.write_text(fixture)
    binary = Path(folder) / "probe"
    subprocess.run(["swiftc", "-parse-as-library", str(root / "Sources/OpenVoiceFlow/UpdateSchedule.swift"),
                    str(path), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
