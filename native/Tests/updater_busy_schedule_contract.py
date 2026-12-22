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
    __METHODS__
}
@main struct Probe {
    @MainActor static func main() {
        let owner = Controller()
        defer { owner.scheduledCheck?.invalidate(); owner.defaults.removePersistentDomain(forName: owner.suiteName) }
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = UpdateSchedule.timeZone
        let daytime = pacific.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 16))!
        let now = pacific.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 19))!
        owner.runScheduledCheckIfDue(now: daytime)
        precondition(owner.controller.updater.calls == 0)
        let nextFire = UpdateSchedule.nextDeadline(after: daytime).addingTimeInterval(60)
        precondition(owner.scheduledCheck!.fireDate == nextFire)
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
        let relaunch = UpdateRelaunch()
        var currentTime = now
        relaunch.now = { currentTime }
        var work: UpdateWork?
        relaunch.activeWork = { work }
        var states: [UpdateProgress?] = []
        var silence: [Bool] = []
        relaunch.onChange = { state, automatic in
            states.append(state)
            silence.append(automatic)
        }
        var installs = 0, resumes = 0
        precondition(!relaunch.shouldPostpone { resumes += 1 }, "idle click must install directly")
        precondition(states == [.restarting] && silence == [false] && resumes == 0)
        relaunch.reset()
        work = .dictation
        precondition(relaunch.shouldPostpone { resumes += 1 })
        precondition(states.last == .some(.waiting(.dictation)) && silence.last == false)
        work = .processing
        relaunch.resumeWhenIdle()
        precondition(relaunch.progress == .waiting(.processing) && resumes == 0)
        work = nil
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        precondition(resumes == 1 && relaunch.progress == .restarting, "resume promptly without another click")
        relaunch.resumeWhenIdle()
        precondition(resumes == 1)
        relaunch.reset()

        // An unattended update waits quietly. A recording can begin between
        // calling the install block and Sparkle asking to relaunch.
        work = .meeting
        relaunch.stageAutomatic { installs += 1 }
        precondition(installs == 0 && relaunch.progress == .waiting(.meeting) && silence.last == true)
        work = nil
        relaunch.resumeWhenIdle()
        relaunch.resumeWhenIdle()
        precondition(installs == 1)
        work = .paste
        precondition(relaunch.shouldPostpone { resumes += 1 })
        precondition(relaunch.progress == .waiting(.paste) && silence.last == true)
        work = nil
        relaunch.resumeWhenIdle()
        relaunch.resumeWhenIdle()
        precondition(resumes == 2 && silence.last == true)
        relaunch.reset()

        // A staged update or postponed relaunch that crosses into the
        // next day must wait until the evening, or for an explicit click.
        currentTime = daytime.addingTimeInterval(86400)
        relaunch.stageAutomatic { installs += 1 }
        precondition(installs == 1 && relaunch.progress == .waitingUntilEvening)
        relaunch.resumeWhenIdle()
        precondition(installs == 1)
        currentTime = UpdateSchedule.nextDeadline(after: currentTime)
        relaunch.resumeWhenIdle()
        precondition(installs == 2 && relaunch.progress == .restarting && silence.last == true)
        currentTime = currentTime.addingTimeInterval(6 * 3600)
        precondition(relaunch.shouldPostpone { resumes += 1 })
        precondition(relaunch.progress == .waitingUntilEvening)
        relaunch.installNow()
        precondition(resumes == 3 && relaunch.progress == .restarting && silence.last == false)
        relaunch.reset()
        currentTime = now

        // Aborting a deferred session must release the block and timer.
        work = .notes
        precondition(relaunch.shouldPostpone { resumes += 1 })
        precondition(silence.last == false)
        relaunch.reset()
        work = nil
        RunLoop.main.run(until: Date().addingTimeInterval(0.65))
        precondition(relaunch.progress == nil && resumes == 3)
        work = .model
        relaunch.stageAutomatic { installs += 1 }
        relaunch.reset()
        work = nil
        relaunch.resumeWhenIdle()
        precondition(installs == 2 && relaunch.progress == nil)
        precondition(!relaunch.shouldPostpone { resumes += 1 })
        RunLoop.main.run(until: Date().addingTimeInterval(15.5))
        precondition(relaunch.progress == .delayed && resumes == 3, "offer recovery without a second install")
        relaunch.reset()
        print("PASS: scheduled checks, automatic install, manual relaunch, cancellation and recovery")
    }
}
'''.replace("__METHODS__", methods)
with TemporaryDirectory() as folder:
    path = Path(folder) / "UpdaterProbe.swift"
    path.write_text(fixture)
    binary = Path(folder) / "probe"
    subprocess.run(["swiftc", "-parse-as-library", str(root / "Sources/OpenVoiceFlow/UpdateSchedule.swift"),
                    str(root / "Sources/OpenVoiceFlow/UpdateRelaunch.swift"), str(path), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
