"""Behavior contracts for evening Pacific automatic updates, installed while idle.

Support question these prevent: "I turned on automatic updates, why am I still
on last month's build until I click Check for Updates?" Sparkle downloads
silently but installs *on quit*, and a menu-bar app never quits — the update
sat staged until Sparkle's week-long impatient interval finally asked.
"""

import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
NATIVE_SOURCES = ROOT / "native" / "Sources" / "OpenVoiceFlow"


def _updater_source() -> str:
    return (NATIVE_SOURCES / "Updater.swift").read_text(encoding="utf-8")


def test_schedule_is_six_pm_pacific_with_evening_catch_up(tmp_path: Path) -> None:
    """A missed evening check never catches up during the following workday."""
    if shutil.which("xcrun") is None:
        pytest.skip("Swift contract requires the macOS Xcode toolchain")

    harness = tmp_path / "main.swift"
    harness.write_text(
        r"""
import Foundation

@main
struct Runner {
    static func main() {
        let iso = ISO8601DateFormatter()
        func at(_ s: String) -> Date { iso.date(from: s)! }

        // 2026-09-16 is PDT (UTC-7): 6 PM Pacific is 01:00Z the next day.
        let deadline = at("2026-09-17T01:00:00Z")
        let evening = at("2026-09-17T02:00:00Z")
        let daytime = at("2026-09-16T20:00:00Z")
        precondition(UpdateSchedule.lastDeadline(before: evening) == deadline)
        precondition(UpdateSchedule.nextDeadline(after: evening) == at("2026-09-18T01:00:00Z"))
        precondition(UpdateSchedule.lastDeadline(before: daytime) == at("2026-09-16T01:00:00Z"))
        precondition(UpdateSchedule.nextDeadline(after: daytime) == deadline)
        // Exactly at the deadline counts as passed.
        precondition(UpdateSchedule.lastDeadline(before: deadline) == deadline)

        precondition(!UpdateSchedule.isCheckDue(now: daytime, lastCheck: nil))
        precondition(!UpdateSchedule.isCheckDue(now: deadline.addingTimeInterval(-1), lastCheck: nil))
        precondition(UpdateSchedule.isCheckDue(now: deadline, lastCheck: nil))
        precondition(UpdateSchedule.isCheckDue(now: evening, lastCheck: daytime))
        precondition(!UpdateSchedule.isCheckDue(now: evening, lastCheck: deadline))
        precondition(UpdateSchedule.isCheckDue(now: at("2026-09-19T01:00:00Z"), lastCheck: deadline))
        // The window closes at midnight, even if the previous check was missed.
        precondition(UpdateSchedule.allowsAutomaticUpdate(at: at("2026-09-17T06:59:59Z")))
        precondition(!UpdateSchedule.allowsAutomaticUpdate(at: at("2026-09-17T07:00:00Z")))
        precondition(!UpdateSchedule.isCheckDue(now: at("2026-09-17T16:00:00Z"), lastCheck: daytime))

        // PST (UTC-8) begins the window at 02:00Z.
        precondition(UpdateSchedule.nextDeadline(after: at("2026-12-10T12:00:00Z")) == at("2026-12-11T02:00:00Z"))
        // After the spring clock change the next deadline is still 6 PM.
        precondition(UpdateSchedule.nextDeadline(after: at("2026-03-08T01:59:00Z")) == at("2026-03-08T02:00:00Z"))
        precondition(UpdateSchedule.nextDeadline(after: at("2026-03-08T02:00:00Z")) == at("2026-03-09T01:00:00Z"))
    }
}
""",
        encoding="utf-8",
    )
    binary = tmp_path / "schedule-contract"
    result = subprocess.run(
        [
            "xcrun",
            "swiftc",
            "-parse-as-library",
            str(NATIVE_SOURCES / "UpdateSchedule.swift"),
            str(harness),
            "-o",
            str(binary),
        ],
        text=True,
        capture_output=True,
        check=False,
    )
    assert result.returncode == 0, result.stderr
    run_result = subprocess.run([str(binary)], text=True, capture_output=True, check=False)
    assert run_result.returncode == 0, run_result.stderr


def test_scheduled_check_uses_the_downloading_driver_and_survives_sleep() -> None:
    """The deadline check must stage the update, not just look, and re-arm on wake."""
    source = _updater_source()
    body = source.split("func runScheduledCheckIfDue(", 1)[1].split("// MARK: Manual updates", 1)[0]

    assert "UpdateSchedule.isCheckDue(" in body
    # checkForUpdateInformation only probes; the background check is the one
    # that downloads under SUAutomaticallyUpdate.
    assert "checkForUpdatesInBackground()" in body
    assert "checkForUpdateInformation()" not in body
    assert "UpdateSchedule.nextDeadline(" in body
    # Timers that sleep through their fire date are not reliable; wake re-runs it.
    assert "NSWorkspace.didWakeNotification" in source
    # The opt-out silences the schedule too.
    assert "guard controller.updater.automaticallyChecksForUpdates else { return }" in body


def test_staged_update_installs_without_waiting_for_quit() -> None:
    """Take Sparkle's install-on-quit handoff and fire it once the app is idle."""
    source = _updater_source()

    hook = source.split("willInstallUpdateOnQuit", 1)[1].split("\n    }\n", 1)[0]
    assert "return true" in hook, "returning false leaves the install waiting on a quit that never comes"

    assert "relaunch.stageAutomatic" in source
    policy = (NATIVE_SOURCES / "UpdateRelaunch.swift").read_text(encoding="utf-8")
    install = policy.split("func resumeWhenIdle()", 1)[1].split("\n    }\n", 1)[0]
    assert "pauseIfNeeded()" in install, "a relaunch mid-dictation would lose the take"
    assert "activeWork()" in policy.split("private func pauseIfNeeded()", 1)[1]
    assert "pending = nil" in install.split("resume()", 1)[0], "the handler must fire once"
    assert "RunLoop.main.add(next, forMode: .common)" in policy

    app = (NATIVE_SOURCES / "OpenVoiceFlowApp.swift").read_text(encoding="utf-8")
    busy = app.split("UpdaterController.shared.relaunch.activeWork = {", 1)[1].split("\n        }\n", 1)[0]
    assert "isRecording" in busy and "isWorking" in busy


def test_sparkle_interval_is_only_a_safety_net() -> None:
    """The interval safety net, like scheduled checks, must respect the window."""
    plist = (ROOT / "native" / "Info.plist").read_text(encoding="utf-8")
    assert "<key>SUAutomaticallyUpdate</key><true/>" in plist
    assert "<key>SUScheduledCheckInterval</key><integer>604800</integer>" in plist
    updater = _updater_source()
    gate = updater.split("mayPerform updateCheck:", 1)[1].split("\n    }", 1)[0]
    assert "updateCheck == .updates ||" in gate, "manual updates remain available all day"
    assert "updater.automaticallyChecksForUpdates && UpdateSchedule.allowsAutomaticUpdate" in gate
    assert "throw NSError" in gate
    assert "func updaterWillRelaunchApplication(" in updater
    assert "DashboardLaunch.markBackgroundInstall(build: build)" in updater
    assert "if self?.relaunch.automatic == true" in updater
