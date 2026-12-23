import Combine
import Foundation

/// A new Mac can prepare its recommended engine while the permissions are
/// being granted. Keep it outside the user's model library until Try it.
@MainActor
final class OnboardingParakeet: ObservableObject {
    enum State: Equatable {
        case idle, downloading(Int), loading, ready, failed
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var confirmed = false
    private let defaults: UserDefaults
    private static let attemptedKey = "onboardingParakeetDownloadStarted"
    private var started = false
    private var generation = 0
    private var task: Task<Void, Never>?
    private var prepared: (ParakeetStaging, Transcriber)?

    var preparing: Bool { task != nil }
    var active: Bool { preparing || prepared != nil }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func startIfEligible(_ controller: AppController) {
        guard !started else { return }
        started = true
        let settings = controller.settings
        guard settings.isNewInstall, !settings.didOnboard, !settings.settingsLoadFailed,
              !defaults.bool(forKey: Self.attemptedKey),
              settings.whisperModel == LocalModel.parakeet.id,
              !controller.modelPreparation.preparing,
              OnboardingModelPolicy.recommended(language: settings.language,
                                                mixed: controller.tools.mixed) == .parakeet,
              let staging = try? ParakeetStaging.make() else { return }

        // A user can cancel and quit before settings.json is ever written.
        // Do not automatically restart a multi-GB transfer on the next launch.
        defaults.set(true, forKey: Self.attemptedKey)
        generation = controller.modelSelectionGeneration
        state = .downloading(0)
        task = Task { [weak self] in
            let candidate = Transcriber(model: LocalModel.parakeet.id)
            do {
                try await candidate.prepareStagedParakeet(in: staging) { [weak self] received, total in
                    guard total > 0 else { return }
                    let percent = Int(100 * Double(received) / Double(total))
                    Task { @MainActor in
                        guard let self, case .downloading(let previous) = self.state,
                              percent > previous else { return }
                        self.state = percent >= 100 ? .loading : .downloading(percent)
                    }
                }
                guard await candidate.isReady(for: LocalModel.parakeet.id) else {
                    throw LocalSpeechError.failed
                }
                guard let self, !Task.isCancelled else { return }
                guard self.stillSelected(controller) else { self.cancel(); return }
                self.prepared = (staging, candidate)
                self.task = nil
                self.state = .ready
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.fail()
            }
        }
    }

    private func stillSelected(_ controller: AppController) -> Bool {
        generation == controller.modelSelectionGeneration &&
            controller.settings.whisperModel == LocalModel.parakeet.id &&
            LocalModel.parakeet.supports(controller.settings.language) &&
            !controller.tools.mixed && !controller.settings.settingsLoadFailed &&
            !controller.modelPreparation.preparing
    }

    func confirm() {
        guard active else { return }
        confirmed = true
    }

    /// Only commit a verified, warm candidate. The normal picker remains
    /// available for retry if the destination changed during setup.
    func use(_ controller: AppController) async -> Bool {
        guard confirmed, let (staging, candidate) = prepared else { return false }
        guard await candidate.isReady(for: LocalModel.parakeet.id),
              prepared?.1 === candidate, stillSelected(controller), !Task.isCancelled else {
            if prepared?.1 === candidate { fail() }
            return false
        }
        do {
            try controller.activate(candidate, choice: .parakeet, beforeActivation: staging.promote)
            cancel()
            return true
        } catch {
            fail()
            return false
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        prepared = nil
        confirmed = false
        state = .idle
    }

    private func fail() {
        cancel()
        state = .failed
    }
}
