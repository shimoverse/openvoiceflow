import Foundation

/// Only work that would be interrupted by quitting belongs here. History
/// and completed dictations never participate in an update decision.
enum UpdateWork: Equatable {
    case dictation, processing, paste, meeting, savingMeeting, transcript, notes, model, deletion

    var detail: String {
        switch self {
        case .dictation: return "Finish your dictation when you’re ready."
        case .processing: return "OpenVoiceFlow is finishing your dictation."
        case .paste: return "OpenVoiceFlow is pasting your last dictation."
        case .meeting: return "Stop the meeting recording when you’re ready."
        case .savingMeeting: return "OpenVoiceFlow is preparing or saving your meeting."
        case .transcript: return "OpenVoiceFlow is transcribing your meeting."
        case .notes: return "OpenVoiceFlow is writing your meeting notes."
        case .model: return "OpenVoiceFlow is setting up your speech model."
        case .deletion: return "OpenVoiceFlow is removing your leaderboard data."
        }
    }
}

enum UpdateProgress: Equatable {
    case waiting(UpdateWork), restarting, delayed

    var label: String {
        switch self {
        case .waiting: return "Update waiting"
        case .restarting: return "Restarting…"
        case .delayed: return "Restart delayed"
        }
    }
}

/// Sparkle calls the relaunch delegate for both an explicit click and an
/// automatic install. The latter gets an earlier install-on-quit callback.
/// Keep just one continuation, even if work starts again between callbacks.
@MainActor
final class UpdateRelaunch {
    var activeWork: () -> UpdateWork? = { nil }
    var onChange: (UpdateProgress?, Bool) -> Void = { _, _ in }
    private(set) var progress: UpdateProgress?
    private(set) var automatic = false
    private var pending: (() -> Void)?
    private var timer: Timer?

    func stageAutomatic(_ install: @escaping () -> Void) {
        automatic = true
        pending = install
        resumeWhenIdle()
    }

    /// False lets Sparkle install immediately. Never also invoke its block.
    func shouldPostpone(_ resume: @escaping () -> Void) -> Bool {
        guard let work = activeWork() else {
            pending = nil
            restarting()
            return false
        }
        pending = resume
        wait(for: work)
        return true
    }

    func resumeWhenIdle() {
        guard let resume = pending else { return }
        if let work = activeWork() {
            wait(for: work)
            return
        }
        pending = nil
        restarting()
        resume()
    }

    private func wait(for work: UpdateWork) {
        publish(.waiting(work))
        schedule(after: 0.5) { $0.resumeWhenIdle() }
    }

    private func restarting() {
        publish(.restarting)
        // Offer recovery only after asking Sparkle to proceed. A long
        // meeting or model setup is not a failed restart.
        schedule(after: 15) { $0.publish(.delayed) }
    }

    private func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor (UpdateRelaunch) -> Void) {
        timer?.invalidate()
        let next = Timer(timeInterval: seconds, repeats: false) { [weak self] fired in
            MainActor.assumeIsolated {
                guard let self, self.timer === fired else { return }
                self.timer = nil
                action(self)
            }
        }
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }

    private func publish(_ value: UpdateProgress?) {
        guard value != progress else { return }
        progress = value
        onChange(value, automatic)
    }

    func reset() {
        timer?.invalidate()
        timer = nil
        pending = nil
        automatic = false
        publish(nil)
    }
}
