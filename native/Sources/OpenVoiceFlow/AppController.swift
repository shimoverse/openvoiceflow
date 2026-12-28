import AppKit
import Combine
import Foundation
import os

/// Dashboard Settings preparation status, scoped to the current selection.
@MainActor
final class ModelPreparationStatus: ObservableObject {
    @Published private(set) var message: String?
    @Published private(set) var errorDetail: String?
    @Published private(set) var canRetry = false
    private var generation = 0
    private var fromOffer = false
    @Published private(set) var target: String?
    @Published private(set) var preparing = false
    func cancel() {
        generation += 1
        task?.cancel()
        task = nil
        preparing = false
        target = nil
        message = nil
        errorDetail = nil
        canRetry = false
    }
    private var task: Task<Void, Never>?

    func selectionChanged(to model: String) {
        guard target != model else { return }
        cancel()
    }

    func retry(controller: AppController) {
        guard canRetry, let target else { return }
        choose(target, controller: controller, fromOffer: fromOffer)
    }

    func choose(_ model: String, controller: AppController, fromOffer: Bool = false) {
        self.fromOffer = fromOffer
        let previousModel = controller.settings.whisperModel
        let eligible = !fromOffer || controller.parakeetOfferContext().canSwitch
        generation += 1
        let current = generation
        task?.cancel()
        target = model
        preparing = true
        // A model switch first checks the cache and (re)loads Core ML; it is
        // not necessarily a transfer. Only progress callbacks label a download.
        message = "Preparing model…"
        errorDetail = nil
        canRetry = false
        task = Task {
            defer { if current == generation { preparing = false } }
            do {
                let progress: Transcriber.DownloadProgressObserver = { [weak self] received, expected in
                    Task { @MainActor in
                        guard let self, current == self.generation, self.preparing, expected > 0 else { return }
                        if received >= expected {
                            self.message = "Preparing model…"
                        } else {
                            self.message = "Downloading \(Int(min(100, max(0, Double(received) / Double(expected) * 100))))%"
                        }
                    }
                }
                if let choice = LocalModel(rawValue: model), choice.needsPreparation {
                    // A failed download, cancelled selection or busy microphone must
                    // leave the user's working model and language untouched.
                    guard choice.available else { throw LocalSpeechError.unavailable }
                    if fromOffer {
                        guard choice == .parakeet, eligible else {
                            throw LocalSpeechError.changedSetup
                        }
                    }
                    let candidate = Transcriber(model: model)
                    try await candidate.downloadSelectedModel(model, progress: progress)
                    guard await candidate.isReady(for: model), current == generation,
                          !Task.isCancelled else { throw CancellationError() }
                    if fromOffer {
                        let context = controller.parakeetOfferContext(preparingOffer: true)
                        guard context.suitable, context.modelID == previousModel else { throw LocalSpeechError.changedSetup }
                        guard context.idle else { throw LocalSpeechError.busy }
                    }
                    try controller.activate(candidate, choice: choice)
                    if fromOffer { controller.recordDiscovery(.offerActivated) }
                } else {
                    let selection = try await controller.selectModel(model)
                    guard !Task.isCancelled, current == generation else { return }
                    if !(await controller.isModelReady(model, generation: selection)) {
                        try await controller.prepareModelForOnboarding(model, generation: selection, progress: progress)
                    }
                    guard await controller.isModelReady(model, generation: selection) else { throw WhistleError.notDownloaded }
                }
                guard !Task.isCancelled, current == generation else { return }
                message = "Ready to transcribe"
            } catch is CancellationError {
                if current == generation {
                    message = "Download stopped"
                    errorDetail = "Try again to prepare this model."
                    canRetry = true
                }
            } catch WhistleError.unsupportedArchitecture {
                guard current == generation else { return }
                message = "Model unavailable"
                errorDetail = WhistleError.unsupportedArchitecture.localizedDescription
            } catch WhistleError.unsupportedLanguage {
                guard current == generation else { return }
                message = "Model unavailable"
                errorDetail = WhistleError.unsupportedLanguage.localizedDescription
            } catch {
                guard current == generation else { return }
                if fromOffer { controller.recordDiscovery(.offerFailed) }
                message = "Couldn’t prepare the model"
                errorDetail = error.localizedDescription
                canRetry = true
            }
        }
    }
}

/// Orchestrates the dictation loop and owns app state. The single source of
/// truth wired into the menu bar, HUD, and dashboard.
///
///   idle → (hotkey down) recording → (hotkey up) transcribing → cleaning
///        → pasting → idle
@MainActor
final class AppController: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var isRecording = false
    @Published private(set) var isWorking = false
    @Published private(set) var pausedUntil: Date?
    @Published private(set) var lastError: String?
    /// Most recent explicitly copied or paste-dispatched text. Pending availability
    /// alone is not completion, and dispatch is not proof of insertion.
    @Published private(set) var lastTranscript: String?
    /// Ephemeral ASR preview for onboarding, NOT proof of Copy or insertion.
    /// Cleared for each take/retry/cancellation; never records completion by itself.
    @Published private(set) var lastRecognizedText: String?
    /// Live words for the onboarding preview. Regular dictation updates only the HUD.
    @Published private(set) var partialTranscript: String?
    /// How long the last take was held, for onboarding's spoken-vs-typed line.
    @Published private(set) var lastSpeechSeconds: Double = 0

    /// Onboarding can request live words independently of the HUD settings.
    var streamPartials = false
    @Published var settings: Settings {
        didSet {
            if isRecording && (!settings.liveTranscript || !settings.echoInsertedText) {
                hud.updateLiveTail("")
            }
            if oldValue.autoPaste != settings.autoPaste ||
                oldValue.prepareVSCodeAccessibility != settings.prepareVSCodeAccessibility {
                electronAccessibility.setEnabled(settings.autoPaste && settings.prepareVSCodeAccessibility)
            }
            if !preserveActiveTakeDuringCloudTransition &&
                (oldValue.backend != settings.backend || oldValue.cleanupModelOverride != settings.cleanupModelOverride) {
                invalidateDictation()
            }
        }
    }
    @Published private(set) var lifecycle = DictationLifecycle()
    @Published private(set) var modeSummary = "Raw transcript — rewriting off"
    @Published private(set) var rewriteIssue: RewriteRecoveryIssue?
    var onRecoveryIssue: ((RewriteRecoveryIssue) -> Void)?
    var onRecoveryResolved: (() -> Void)?
    private var cloudGate = CloudRewriteGate()
    private var preserveActiveTakeDuringCloudTransition = false
    @Published private(set) var cloudStatusMessage: String?
    @Published private(set) var cloudChecking = false
    private var validationTask: Task<Void, Never>?
    var keyRead: (Backend) -> String? = { Keychain.key(for: $0) }
    var keyWrite: (String, Backend) -> Bool = { key, backend in
        let saved = Keychain.setKey(key.isEmpty ? nil : key, for: backend)
        return saved && (key.isEmpty ? Keychain.key(for: backend) == nil : Keychain.key(for: backend) == key)
    }
    var validateCloudProvider: (Backend, String, String) async -> RewriteFailure? = { backend, key, model in
        await OpenAICompatibleCleanup(backend: backend, apiKey: key, modelOverride: model).validateConfiguration()
    }
    private struct Take {
        let id: UUID
        let destination: DictationDestination
        let settings: Settings
        let mode: RewriteMode
        let style: Settings.Style
        let context: String
    }
    private var take: Take?
    private var lastTake: Take?
    private var producedRaw: (id: UUID, text: String, appName: String)?

    func copyPending(_ item: DictationLifecycle.Pending, clipboard: DictationPasteboard? = nil) {
        guard let stored = lifecycle.pending.first(where: { $0.id == item.id }) else { return }
        guard Paster.copy(stored.text, clipboard: clipboard) else {
            hud.show(.recovery("Copy unavailable — result retained"),
                     autoHideAfter: HUDPresentationPolicy.dwell(for: .copyRequired))
            return
        }
        completePending(stored.id, updateTranscript: true)
        hud.show(.result(tail: "Copied — paste manually"),
                 autoHideAfter: HUDPresentationPolicy.dwell(for: .routineReceipt))
    }
    func dismissPending(_ id: UUID) {
        if pasteLastID == id { pasteLastID = nil }
        lifecycle.removePending(id)
    }

    func chooseBackend(_ backend: Backend, modelOverride: String? = nil) {
        if backend.needsAPIKey && settings.backend == backend && (isRecording || isWorking) {
            cloudStatusMessage = "Finish this dictation, then check the key and model again. AI cleanup stays on."
            return
        }
        guard backend != .onDevice || NativeRewrite.available else {
            lastError = "On-device rewrite unavailable. Enable Apple Intelligence on a supported Mac; rewriting remains unchanged."
            return
        }
        validationTask?.cancel()
        let recheckingActiveCloud = backend.needsAPIKey && settings.backend == backend
        let epoch = cloudGate.begin(backend, settings: &settings)
        settings.save()
        rewriteIssue = nil
        cloudChecking = false
        lastError = nil
        if backend.needsAPIKey {
            let key = keyRead(backend) ?? ""
            guard !key.isEmpty else {
                let issue = cloudGate.finish(backend, epoch: epoch, failure: .missingKey,
                                             keyStored: false, settings: &settings)
                settings.save()
                cloudStatusMessage = "Enter an API key to enable AI cleanup. Raw dictation remains on."
                rewriteIssue = issue
                if let issue { onRecoveryIssue?(issue) }
                return
            }
            runCloudValidation(key, for: backend, epoch: epoch, storeNew: false,
                               previouslyValidated: recheckingActiveCloud, modelOverride: modelOverride)
        } else {
            cloudStatusMessage = nil
            onRecoveryResolved?()
        }
    }
    private func runCloudValidation(_ key: String, for backend: Backend, epoch: Int, storeNew: Bool,
                                    previouslyValidated: Bool = false, modelOverride: String? = nil) {
        validationTask?.cancel()
        cloudChecking = true
        cloudStatusMessage = "Checking API key and selected model…"
        let model = modelOverride ?? settings.cleanupModelOverride
        validationTask = Task { [weak self] in
            guard let self else { return }
            let failure = await validateCloudProvider(backend, key, model)
            guard !Task.isCancelled, epoch == cloudGate.epoch,
                  settings.pausedCloudBackend == backend else { return }
            let matchesSavedKey = keyRead(backend) == key
            let stored = failure == nil ? (storeNew ? keyWrite(key, backend) : matchesSavedKey)
                                        : (!storeNew && matchesSavedKey)
            preserveActiveTakeDuringCloudTransition = isRecording || isWorking
            if failure == nil && stored && modelOverride != nil { settings.cleanupModelOverride = model }
            let issue = cloudGate.finish(backend, epoch: epoch, failure: failure,
                                         keyStored: stored, previouslyValidated: previouslyValidated,
                                         settings: &settings)
            preserveActiveTakeDuringCloudTransition = false
            settings.save()
            cloudChecking = false
            if let issue {
                cloudStatusMessage = issue.paused
                    ? "\(issue.title). AI cleanup is off; raw dictation still works."
                    : "\(issue.title). The previous key stays on; this check can be retried later."
                rewriteIssue = issue
                onRecoveryIssue?(issue)
            } else {
                cloudStatusMessage = "Key and model accepted — AI cleanup on."
                rewriteIssue = nil
                onRecoveryResolved?()
            }
        }
    }
    /// Editing an active cloud key keeps the saved key in use until a new key
    /// is submitted. Pending setup stays raw; partial drafts are never saved
    /// or sent to a provider.
    func beginCloudKeyEdit(for backend: Backend) {
        guard backend.needsAPIKey else { return }
        validationTask?.cancel()
        cloudChecking = false
        if settings.backend == backend {
            cloudStatusMessage = "Your saved key stays active until the new key is checked."
            return
        }
        let changed = settings.backend != .none || settings.pausedCloudBackend != backend || settings.pausedCloudReason != nil
        _ = cloudGate.begin(backend, settings: &settings)
        if changed { settings.save() }
        cloudChecking = false
        cloudStatusMessage = "Enter the complete API key to check it. Raw dictation remains on."
        rewriteIssue = nil
    }
    /// One bounded, potentially metered check after key entry or explicit
    /// Retry. Failed drafts never replace a previously saved working key.
    func provideCloudKey(_ key: String, for backend: Backend, modelOverride: String? = nil) {
        guard backend.needsAPIKey else { return }
        if settings.backend == backend && (isRecording || isWorking) {
            cloudStatusMessage = "Finish this dictation, then check the key again. Your saved key stays active."
            return
        }
        validationTask?.cancel()
        let savedKey = keyRead(backend)
        let recheckingActiveCloud = !key.isEmpty && settings.backend == backend && savedKey == key
        let epoch = cloudGate.begin(backend, settings: &settings)
        settings.save()
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let removed = keyWrite("", backend)
            let issue = cloudGate.finish(backend, epoch: epoch, failure: removed ? .missingKey : .storageUnavailable,
                                         keyStored: false, settings: &settings)
            settings.save()
            cloudChecking = false
            cloudStatusMessage = removed
                ? "API key removed. Enter a new key to enable AI cleanup; raw dictation remains on."
                : "Could not remove the API key. Unlock Keychain and try again; AI cleanup remains off."
            rewriteIssue = issue
            if let issue { onRecoveryIssue?(issue) }
            return
        }
        runCloudValidation(key, for: backend, epoch: epoch, storeNew: savedKey != key,
                           previouslyValidated: recheckingActiveCloud, modelOverride: modelOverride)
    }
    /// Validate a completed model draft without changing the committed backend
    /// or model; a failed check leaves the previous working configuration on.
    func provideCloudModel(_ model: String, for backend: Backend) {
        guard backend.needsAPIKey, settings.backend == backend,
              !isRecording && !isWorking && !cloudChecking,
              model != settings.cleanupModelOverride else { return }
        guard let key = keyRead(backend), !key.isEmpty else {
            cloudStatusMessage = "Saved API key unavailable. Recheck the key before changing models."
            return
        }
        validationTask?.cancel()
        cloudChecking = true
        cloudStatusMessage = "Checking selected model…"
        let previous = settings.cleanupModelOverride
        let epoch = cloudGate.epoch
        validationTask = Task { [weak self] in
            guard let self else { return }
            let failure = await validateCloudProvider(backend, key, model)
            guard !Task.isCancelled else { return }
            cloudChecking = false
            guard epoch == cloudGate.epoch, settings.backend == backend,
                  settings.cleanupModelOverride == previous, keyRead(backend) == key else {
                cloudStatusMessage = "Setup changed during the check. Check the model again."
                return
            }
            if let failure {
                cloudStatusMessage = "\(RewriteRecoveryIssue(backend: backend, reason: failure, paused: false).title). Previous model stays active."
                return
            }
            preserveActiveTakeDuringCloudTransition = isRecording || isWorking
            settings.cleanupModelOverride = model
            let saved = settings.save()
            if !saved { settings.cleanupModelOverride = previous }
            preserveActiveTakeDuringCloudTransition = false
            cloudStatusMessage = saved ? "Model accepted — AI cleanup stays on." : "Could not save model. Previous model stays active."
        }
    }
    func presentPausedCloudRecovery() {
        guard let backend = settings.pausedCloudBackend, backend.needsAPIKey else { return }
        let reason = RewriteFailure(rawValue: settings.pausedCloudReason ?? "") ?? .missingKey
        let issue = RewriteRecoveryIssue(backend: backend, reason: reason, paused: true)
        rewriteIssue = issue
        onRecoveryIssue?(issue)
    }
    func setRewriteMode(_ mode: RewriteMode, for bundleID: String?) {
        recordDiscovery(.settingsRewriteModeChanged)
        // This action is app-scoped. Unknown/self must never become a global edit.
        guard let bundleID, !bundleID.isEmpty, bundleID != "app.openvoiceflow",
              bundleID != Bundle.main.bundleIdentifier else { return }
        settings.appRewriteModes[bundleID] = mode
        settings.save()
    }
    private func recoverProduced() {
        if let producedRaw {
            lifecycle.recover(producedRaw.text, operation: producedRaw.id, notice: "Cancelled — raw transcript ready to copy in History", appName: producedRaw.appName)
            self.producedRaw = nil
        }
    }
    let rewriteTargets = RewriteTargetTracker()
    @Published var showModelGuide = false
    let modelPreparation = ModelPreparationStatus()
    let meetingStore = MeetingStore()
    @Published private(set) var meetingOperation = false
    @Published private(set) var notesRequestErrorID: UUID?
    @Published private(set) var notesRequestError: String?

    func startMeetingRecording() async {
        guard !isRecording, !isWorking, !meetingOperation,
              !meetingStore.isRecording, !meetingStore.isTranscribing, !meetingStore.isFinalizing else { return }
        meetingOperation = true
        defer { meetingOperation = false }
        lastError = nil
        let language = settings.language
        recordDiscovery(.meetingRecordRequested)
        await meetingStore.startRecording { [transcriber] samples in
            try await transcriber.transcribe(samples, language: language)
        }
        if meetingStore.isRecording { recordDiscovery(.meetingRecordingStarted) }
    }

    func stopMeetingRecording() async {
        let wasRecording = meetingStore.isRecording
        await meetingStore.stopRecording()
        if wasRecording { recordDiscovery(.meetingRecordingStopped) }
    }

    func pauseMeetingRecording() {
        meetingStore.pauseRecording()
        recordDiscovery(.meetingRecordingPaused)
    }
    func resumeMeetingRecording() {
        do {
            try meetingStore.resumeRecording()
            recordDiscovery(.meetingRecordingResumed)
        } catch {}
    }

    func retryMeetingNotes(_ meeting: MeetingRecord) async {
        guard !meetingOperation, !meetingStore.isRecording,
              !meetingStore.isTranscribing, !meetingStore.isFinalizing,
              meetingStore.notesGenerationID == nil else {
            notesRequestErrorID = meeting.id
            notesRequestError = "Notes could not start while another meeting operation is running. Retry when it finishes."
            return
        }
        notesRequestErrorID = nil
        notesRequestError = nil
        // Saved-text generation is independent of dictation; don't claim the
        // controller's meetingOperation lock or block the Fn recording path.
        recordDiscovery(.meetingNotesRequested)
        do { try await meetingStore.generateNotes(for: meeting) }
        catch {
            lastError = error.localizedDescription
            // The store owns failures after generation starts; preflight failures
            // (e.g. damaged library) still need a visible, meeting-scoped result.
            if meetingStore.notesFailureID != meeting.id {
                notesRequestErrorID = meeting.id
                notesRequestError = "Notes failed: \(error.localizedDescription). Try creating the notes again."
            }
        }
    }

    func importMeetingAudio(_ url: URL) async {
        guard !isRecording, !isWorking, !meetingOperation, !meetingStore.isRecording, !meetingStore.isFinalizing else { return }
        meetingOperation = true
        defer { meetingOperation = false }
        do {
            let meeting = try await meetingStore.importAudio(url)
            recordDiscovery(.meetingAudioImported)
            let language = settings.language
            try await meetingStore.transcribe(meeting) { [transcriber] samples in
                try await transcriber.transcribe(samples, language: language)
            }
        } catch { lastError = error.localizedDescription }
    }

    func transcribeMeeting(_ meeting: MeetingRecord) async {
        guard !isRecording, !isWorking, !meetingOperation, !meetingStore.isRecording, !meetingStore.isFinalizing else { return }
        meetingOperation = true
        defer { meetingOperation = false }
        let language = settings.language
        recordDiscovery(.meetingTranscriptionRequested)
        do {
            try await meetingStore.transcribe(meeting) { [transcriber] samples in
                try await transcriber.transcribe(samples, language: language)
            }
        } catch { lastError = error.localizedDescription }
    }

    // Ported feature stores (dictionary, snippets, styles, profile, history).
    let profileStore = ProfileStore()
    let dictionaryStore = DictionaryStore()
    let snippetStore = SnippetStore()
    let styleStore = StyleStore()
    let historyStore = HistoryStore()
    let muse = MuseDictation()
    let router = RouterDictation()
    let tools = DictationTools()
    @Published private(set) var privateMode = UserDefaults.standard.bool(forKey: "privateDictation")
    private var routerConsent: UUID?
    let analyticsIdentity = AnalyticsIdentityStore()
    /// Which panes and features get used. Local counters; shared only under
    /// the same opt-out switch as the rest of the analytics payload.
    let usageCounters = UsageCounters()
    let productUsage = ProductUsageReporter()
    let analyticsClient = AnalyticsClient()
    let referralClient = ReferralClient()

    /// Today's dictated words — read straight from the persisted stats.
    var wordsToday: Int { historyStore.wordsToday }

    private let log = Logger(subsystem: "app.openvoiceflow", category: "controller")
    @Published private(set) var pasteShortcut = PasteShortcut(
        rawValue: UserDefaults.standard.string(forKey: PasteShortcut.preference) ?? "") ?? .off
    @Published private(set) var shortcutWarning: String?
    private let pasteRegistration = PasteShortcutRegistration()
    private(set) var replaying = false
    private var pasteLastID: UUID?
    private let hotkey: HotkeyEngine
    private let audio = AudioCapture()
    private var transcriber: Transcriber
    private let hud = HUDController()
    private let electronAccessibility = ElectronAccessibilityPrewarmer()

    /// Hard ceiling so a missed hotkey-up can't record forever (Python H2).
    private var maxRecordingSeconds: Double { settings.maxRecordingSeconds }
    /// Below this a take is too brief to transcribe reliably — nudge, don't error.
    private let minSpeakSeconds: Double = 0.5
    private var maxRecordTask: Task<Void, Never>?
    private var partialTask: Task<Void, Never>?
    private var localProgress = LocalSpeechProgress()
    private var dictationTask: Task<Void, Never>?
    private var resumeTask: Task<Void, Never>?
    private var pressTime = Date.distantPast
    private var lastSamples: [Float] = []
    private(set) var modelSelectionGeneration = 0
    private var dictationGeneration = 0

    private func invalidateDictation() {
        cancelLiveDictation()
        recoverProduced()
        lastRecognizedText = nil
        lifecycle.invalidate()
        take = nil
        lastTake = nil
        dictationGeneration += 1
        maxRecordTask?.cancel()
        partialTask?.cancel()
        partialTask = nil
        dictationTask?.cancel()
        dictationTask = nil
        lastSamples = [] // Do not retry audio captured under a previous model.
        if isRecording { _ = audio.stop(); isRecording = false }
        if privateMode { audio.discard() }
        isWorking = false
        partialTranscript = nil
        hud.hide() // A hot swap is a cancellation, not a failed transcription.
    }

    private func validateSelection(_ model: String, generation: Int) throws {
        guard settings.whisperModel == model, modelSelectionGeneration == generation else {
            throw CancellationError()
        }
    }

    /// Menu-bar icon state derived from the controller state (design 02).
    var iconState: StatusIconState {
        if lastError != nil { return .error }
        if pausedUntil != nil { return .paused }
        if isRecording { return .listening }
        if isWorking { return .working }
        return .idle
    }

    var isPaused: Bool { pausedUntil != nil }

    let isExistingInstall: Bool

    init(settings: Settings = .load()) {
        var settings = settings
        // Decide before onboarding writes anything. A fresh install is still
        // fresh on the next launch even if the user chose Whisper during setup.
        let defaults = UserDefaults.standard
        let key = "wasOnboardedBefore081"
        if settings.settingsLoadFailed {
            isExistingInstall = false
        } else if settings.isNewInstall {
            isExistingInstall = false
            defaults.set(false, forKey: key)
            settings.whisperModel = OnboardingModelPolicy.recommended(
                language: settings.language, mixed: defaults.bool(forKey: "mixedEnglishHindi")
            ).id
        } else {
            isExistingInstall = defaults.object(forKey: key) as? Bool ?? settings.didOnboard
            defaults.set(isExistingInstall, forKey: key)
        }
        self.settings = settings
        self.hotkey = HotkeyEngine(hotkey: settings.hotkey)
        self.transcriber = Transcriber(model: settings.whisperModel)
        usageCounters.onRecord = { [weak self] event in
            guard let self, self.settings.shareAnalytics, !self.privateMode,
                  !self.settings.settingsLoadFailed, !self.analyticsClient.isDeleting else { return }
            self.productUsage.record(event, preference: self.settings.googleAnalyticsPreference)
        }
        pasteRegistration.onPress = { [weak self] in self?.requestLastPaste() }
        historyStore.onDailyWordsCleared = { [weak self, weak analyticsClient] in
            self?.pasteLastID = nil
            self?.lifecycle.clearResults()
            self?.tools.clearMetrics()
            analyticsClient?.historyCleared()
        }
        electronAccessibility.setEnabled(settings.autoPaste && settings.prepareVSCodeAccessibility)
        // Best-effort, once per installation — see ReferralAttributionCapture.
        ReferralAttributionCapture.captureIfNeeded(ownDeviceId: analyticsIdentity.identity.deviceId)
        hotkey.captureConfiguration = { [weak self] destination in
            guard let self else { return nil }
            let snapshot = self.settings
            return DictationCapture(settings: snapshot,
                mode: RewriteRouting.resolve(bundleID: destination.bundleID, settings: snapshot),
                style: self.styleStore.map[destination.appName].flatMap(Settings.Style.init(rawValue:)) ?? snapshot.style,
                museConsent: self.streamPartials || self.privateMode ? nil : self.muse.consent,
                routerConsent: self.streamPartials || self.privateMode ? nil : self.router.consent,
                privateMode: self.privateMode)
        }
        hotkey.onPress = { [weak self] destination, configuration in
            self?.startRecording(destination: destination, configuration: configuration)
        }
        hotkey.onRelease = { [weak self] in self?.stopAndProcess() }
        audio.onLevel = { [weak self] level in
            Task { @MainActor [weak self] in self?.hud.updateLevel(level) }
        }
        NotificationCenter.default.addObserver(
            forName: .ovfRetryTranscription, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.retryLastTranscription() }
        }
    }

    func setGoogleAnalyticsPreference(_ preference: Settings.GoogleAnalyticsPreference) {
        productUsage.reset()
        settings.googleAnalyticsPreference = preference
        if !settings.save() {
            settings.googleAnalyticsPreference = .deny
        }
    }

    func recordDiscovery(_ action: UsageCounters.Event) {
        guard settings.shareAnalytics, !privateMode, !settings.settingsLoadFailed,
              !analyticsClient.isDeleting, !analyticsIdentity.storageFailed,
              !usageCounters.storageFailed else { return }
        usageCounters.record(action)
    }

    func parakeetOfferContext(preparingOffer: Bool = false) -> ParakeetOfferContext {
        let idle = settings.didOnboard && !settings.settingsLoadFailed && !privateMode &&
            !isRecording && !isWorking && !replaying && !meetingOperation &&
            !meetingStore.isRecording && !meetingStore.isTranscribing && !meetingStore.isFinalizing &&
            meetingStore.notesGenerationID == nil &&
            !analyticsClient.isDeleting && (preparingOffer || !modelPreparation.preparing)
        return ParakeetOfferContext(
            existingInstall: isExistingInstall, modelID: settings.whisperModel,
            language: settings.language, mixed: tools.mixed,
            cloudSpeech: muse.consent != nil || router.consent != nil,
            available: LocalModel.parakeet.available,
            enoughSpace: preparingOffer || OnboardingModelPolicy.hasParakeetSpace, idle: idle)
    }

    // MARK: listening lifecycle

    /// Prepares the local speech engine for onboarding, forwarding WhisperKit's
    /// real byte counts so the view can show size, rate and ETA.
    func prepareModelForOnboarding(_ model: String, generation: Int,
        progress: @escaping Transcriber.DownloadProgressObserver
    ) async throws {
        try validateSelection(model, generation: generation)
        try await transcriber.downloadSelectedModel(model, progress: progress)
        try validateSelection(model, generation: generation)
    }

    /// Prepare an isolated engine so retrying or cancelling setup never
    /// replaces a working selection with a partial download.
    func prepareOnboardingChoice(_ choice: LocalModel,
        progress: @escaping Transcriber.DownloadProgressObserver
    ) async throws -> Int {
        guard choice.available else { throw LocalSpeechError.unavailable }
        guard choice.supports(settings.language), choice != .parakeet || !tools.mixed else {
            throw LocalSpeechError.language
        }
        let generation = modelSelectionGeneration
        let candidate = Transcriber(model: choice.id)
        try await candidate.downloadSelectedModel(choice.id, progress: progress)
        guard await candidate.isReady(for: choice.id), generation == modelSelectionGeneration,
              !Task.isCancelled else { throw CancellationError() }
        guard choice != .parakeet || !tools.mixed else { throw LocalSpeechError.language }
        try activate(candidate, choice: choice)
        return modelSelectionGeneration
    }

    func activate(_ candidate: Transcriber, choice: LocalModel,
                  beforeActivation: () throws -> Void = {}) throws {
        guard !meetingOperation, !meetingStore.isRecording, !meetingStore.isTranscribing,
              !meetingStore.isFinalizing, !isRecording, !isWorking, !replaying else { throw LocalSpeechError.busy }
        guard choice.supports(settings.language) else { throw LocalSpeechError.language }
        var proposed = settings
        proposed.whisperModel = choice.id
        guard proposed.save(requiringSettingsWrite: true) else { throw LocalSpeechError.saveFailed }
        // First-run staging already matches the saved recommendation. Only
        // move its files after the busy, language and persistence checks.
        try beforeActivation()
        modelSelectionGeneration += 1
        invalidateDictation()
        transcriber = candidate
        settings = proposed
        lastError = nil
    }

    /// Onboarding's engine choice. Unlike `updateModel` this awaits the swap,
    /// so the download the caller starts next fetches the chosen model instead
    /// of racing the transcriber's async set.
    @discardableResult
    func selectModel(_ name: String) async throws -> Int {
        guard !meetingOperation, !meetingStore.isRecording, !meetingStore.isTranscribing, !meetingStore.isFinalizing else {
            throw NSError(domain: "OpenVoiceFlow", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Finish the meeting transcription before changing speech models."])
        }
        try Task.checkCancellation()
        if name == WhistleEngine.modelID {
            #if !arch(arm64)
            throw WhistleError.unsupportedArchitecture
            #endif
            if !WhistleEngine.supports(language: settings.language) {
                throw WhistleError.unsupportedLanguage
            }
        }
        guard name != settings.whisperModel else { return modelSelectionGeneration }
        modelSelectionGeneration += 1
        let generation = modelSelectionGeneration
        invalidateDictation()
        settings.whisperModel = name
        settings.save()
        recordDiscovery(.speechModelChanged)
        lastError = nil
        modelPreparation.selectionChanged(to: name)
        await transcriber.setModel(name, generation: generation)
        try validateSelection(name, generation: generation)
        return generation
    }

    /// Whether the speech model is already resident — lets onboarding skip the
    /// download card on a reinstall.
    func isModelReady(_ model: String, generation: Int) async -> Bool {
        guard (try? validateSelection(model, generation: generation)) != nil else { return false }
        let ready = await transcriber.isReady(for: model)
        return ready && (try? validateSelection(model, generation: generation)) != nil
    }

    /// Begin listening for the hotkey. Returns false if the tap couldn't start
    /// (missing Accessibility/Input Monitoring) so the UI can surface it.
    @discardableResult
    func startListening() -> Bool {
        defer { refreshPasteShortcut() }
        hotkey.hotkey = settings.hotkey
        guard hotkey.start() else {
            isListening = false
            return false
        }
        isListening = true
        lastError = nil
        Task { try? await transcriber.warmUp() }  // preload model off the hot path
        return true
    }

    func stopListening() {
        pasteRegistration.stop()
        hotkey.stop()
        invalidateDictation()
        isListening = false
        if isRecording { _ = audio.stop(); isRecording = false }
    }

    /// "Pause for 1 hour" (design 02, item 4). Hotkey is ignored while paused.
    func pause(for interval: TimeInterval = 3600) {
        stopListening()
        pausedUntil = Date().addingTimeInterval(interval)
        recordDiscovery(.dictationPaused)
        resumeTask?.cancel()
        resumeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(interval))
            if !Task.isCancelled { self?.resume() }
        }
    }

    func resume() {
        resumeTask?.cancel()
        pausedUntil = nil
        _ = startListening()
        recordDiscovery(.dictationResumed)
    }

    func setPrivateMode(_ enabled: Bool) {
        guard enabled != privateMode, !isRecording, !isWorking, !replaying else { return }
        invalidateDictation()
        audio.discard()
        pasteLastID = nil
        privateMode = enabled
        if enabled { productUsage.reset() }
        DictationDiagnostics.shared.setPrivateMode(enabled)
        UserDefaults.standard.set(enabled, forKey: "privateDictation")
    }

    func historyChanged(_ entry: HistoryEntry) {
        dismissPending(entry.id)
        if lastTranscript == entry.text { lastTranscript = nil }
        if lastTake?.id == entry.id {
            lastTake = nil
            lastSamples = []
            audio.discard()
        }
    }

    private func speechLanguage(_ take: Take) -> String {
        let model = take.settings.whisperModel
        return tools.mixed && !streamPartials && LocalModel.allowsMixed(model)
            ? "en+hi" : take.settings.language
    }

    private func privateResult(_ samples: [Float], take: Take) async {
        // No generation of a review item, provider request, Retry buffer,
        // cleanup, usage counter or History entry on any exit.
        defer { if lifecycle.isCurrent(take.id) { self.take = nil } }
        do {
            let text = try await transcriber.transcribe(samples, language: speechLanguage(take))
            guard lifecycle.isCurrent(take.id), privateMode, !Task.isCancelled else { return }
            guard !text.isEmpty else { hud.show(.tooShort); return }
            var showedDispatch = false
            let status = await Paster.deliver(text, allowClipboard: {
                take.settings.copyToClipboard && self.settings.copyToClipboard
            }, to: take.destination, isCurrent: {
                self.lifecycle.isCurrent(take.id) && self.privateMode && self.settings.autoPaste && !Task.isCancelled
            }, allowWindowOnlyPaste: false, onExtendedWait: {
                showedDispatch = true
                self.hud.show(.result(tail: "Private paste sent"), autoHideAfter: HUDPresentationPolicy.dwell(for: .routineReceipt))
            })
            guard lifecycle.isCurrent(take.id) else { return }
            if showedDispatch && status == .pasteDispatched { return }
            let notice: String
            switch status {
            case .pasteDispatched: notice = "Private paste sent"
            case .pasteUnconfirmed: notice = "Check the editor. No private copy saved."
            default: notice = "Private paste unavailable. Nothing saved."
            }
            hud.show(status == .pasteDispatched ? .result(tail: notice) : .recovery(notice), autoHideAfter: 2)
        } catch {
            guard lifecycle.isCurrent(take.id) else { return }
            hud.show(.recovery("Local dictation failed. Nothing saved."), autoHideAfter: 2)
        }
    }

    private func preparedForDelivery(_ text: String, source: String, cloud: Bool, snippet: Bool = false) -> String {
        guard !streamPartials else { return text }
        let ready = snippet ? text : tools.transform(text)
        tools.finish(text: ready, provider:source, cloud:cloud)
        return ready
    }

    func setPasteShortcut(_ value: PasteShortcut) {
        pasteShortcut = value
        UserDefaults.standard.set(value.rawValue, forKey: PasteShortcut.preference)
        refreshPasteShortcut()
    }

    private func refreshPasteShortcut() {
        shortcutWarning = pasteRegistration.configure(
            isListening && settings.didOnboard ? pasteShortcut : .off, hotkey: settings.hotkey)
    }

    private func requestLastPaste() {
        recordDiscovery(.pasteLastRequested)
        guard isListening, !privateMode, !streamPartials, !isWorking, !isRecording, !replaying else { return }
        guard let id = pasteLastID, lifecycle.isCurrent(id),
              let result = lifecycle.pending.first(where: { $0.id == id }) else {
            hud.show(.recovery("No recent dictation. Dictate first or open History."),
                     autoHideAfter: HUDPresentationPolicy.dwell(for: .copyRequired))
            return
        }
        // Capture the new application and clipboard at the user's shortcut.
        // Never use the original recording's target or read old History.
        let choice = pasteShortcut
        replaying = true
        // The shortcut has no recording interval. Bind its field before a
        // queued task can pick up a different editor in the same process.
        let target = DictationDestination.captureEvent()
            .captureFocusedFieldAtStart().validatedAtRelease()
        Task { @MainActor in
            defer { replaying = false }
            await pasteLast(result, to: target, shortcut: choice)
        }
    }

    private func pasteLast(_ result: DictationLifecycle.Pending, to destination: DictationDestination,
                           shortcut: PasteShortcut) async {
        let valid = {
            self.isListening && !self.isRecording && !self.isWorking && !self.streamPartials &&
            self.pasteShortcut == shortcut && shortcut != .off && self.pasteLastID == result.id &&
            self.lifecycle.isCurrent(result.id) && !Task.isCancelled
        }
        guard valid() else { return }
        // The shortcut uses the clipboard only with consent and restores any temporary write.
        let pasteStarted = ProcessInfo.processInfo.systemUptime
        var pasteDetail: PasteFailureDetail?
        let original = take
        let reporting = (settings.shareAnalytics, DictationDiagnostics.shared.enabled)
        let copyAllowed = settings.copyToClipboard
        let status = await Paster.deliver(result.text, allowClipboard: { copyAllowed && self.settings.copyToClipboard },
                                           to: destination, isCurrent: valid, onFailure: { pasteDetail = $0 })
        recordPasteOutcome(status, attempted: true, detail: pasteDetail, take: original,
                           destination: destination, current: valid(), reporting: reporting,
                           duration: ProcessInfo.processInfo.systemUptime - pasteStarted)
        if status == .pasteDispatched {
            completePending(result.id, updateTranscript: valid())
        }
        guard valid() else { return }
        let notice: String
        switch status {
        case .pasteDispatched: notice = "Last dictation sent"
        case .pasteUnconfirmed: notice = "Check the editor. If missing, copy from History."
        case .accessibilityMissing: notice = "Allow Accessibility to paste"
        case .targetChanged: notice = "Focus changed. Try the shortcut again."
        case .fieldUnverified, .unsafeField: notice = "Select an editable field or open History."
        case .copyAvailable: notice = "Paste unavailable. Try again or open History."
        }
        hud.show(status == .pasteDispatched ? .result(tail: notice) : .recovery(notice), autoHideAfter: HUDPresentationPolicy.dwell(
            for: status == .pasteDispatched ? .routineReceipt : .copyRequired))
    }

    func updateHotkey(_ newHotkey: Hotkey) {
        recordDiscovery(.settingsHotkeyChanged)
        guard newHotkey != settings.hotkey else { return }
        settings.hotkey = newHotkey
        // A new key has to be learned from scratch, so the chip comes back for
        // another 7 days rather than staying gone.
        settings.hotkeyLearnedAt = nil
        settings.save()
        if isListening { stopListening(); startListening() }
    }

    /// Change the transcription model at runtime so a Settings change takes
    /// effect without an app restart: the live `Transcriber` drops its loaded
    /// model and reloads the new one off the hot path.
    func updateModel(_ name: String) {
        guard name != settings.whisperModel else { return }
        if name == WhistleEngine.modelID {
            #if !arch(arm64)
            lastError = WhistleError.unsupportedArchitecture.localizedDescription
            return
            #endif
        }
        guard name != WhistleEngine.modelID || WhistleEngine.supports(language: settings.language) else {
            lastError = WhistleError.unsupportedLanguage.localizedDescription
            return
        }
        modelSelectionGeneration += 1
        let generation = modelSelectionGeneration
        invalidateDictation()
        settings.whisperModel = name
        settings.save()
        lastError = nil
        modelPreparation.selectionChanged(to: name)
        // setModel no longer loads (onboarding needs the swap and the download
        // decoupled); the Settings path still wants the hot-swap immediately.
        Task {
            await transcriber.setModel(name, generation: generation)
            guard (try? validateSelection(name, generation: generation)) != nil else { return }
            try? await transcriber.warmUp()
        }
    }

    private func reportDiagnostic(_ stage: DiagnosticStage, _ reason: DiagnosticReason,
                                  take captured: Take? = nil, duration: TimeInterval = 0,
                                  engine: String = "unknown", destination: DictationDestination? = nil,
                                  allowAutomatic: Bool = true) {
        guard !privateMode, !settings.settingsLoadFailed, let captured = captured ?? take else { return }
        let target = destination ?? captured.destination
        DictationDiagnostics.shared.record(.init(
            stage: stage, reason: reason, destination: DiagnosticEvent.destination(target.bundleID),
            model: DiagnosticEvent.model(captured.settings.whisperModel), backend: captured.settings.backend.rawValue,
            engine: engine, durationMs: DiagnosticEvent.milliseconds(duration),
            autoPaste: captured.settings.autoPaste && settings.autoPaste,
            cursorPaste: DestinationAccess.cursorPasteEnabled(in: .standard),
            clipboardCopy: captured.settings.copyToClipboard && settings.copyToClipboard),
            operation: captured.id, allowAutomatic: allowAutomatic)
    }

    private func transcriptionDiagnostic(_ error: Error) -> DiagnosticReason {
        switch error {
        case LocalSpeechError.timeout, WhistleError.timedOut: return .transcriptionTimeout
        case LocalSpeechError.unavailable, LocalSpeechError.missing, WhistleError.notDownloaded,
             WhistleError.unsupportedArchitecture, WhistleError.sandboxUnavailable: return .modelUnavailable
        case LocalSpeechError.integrity, WhistleError.integrity: return .modelIntegrity
        case LocalSpeechError.language, WhistleError.unsupportedLanguage: return .unsupportedLanguage
        default: return .transcriptionFailed
        }
    }

    private func recordPasteOutcome(_ status: DeliveryStatus, attempted: Bool, detail: PasteFailureDetail?,
                                    take: Take?, destination: DictationDestination, current: Bool,
                                    reporting: (usage: Bool, errors: Bool), duration: Double) {
        // A new take can start after dispatch but before the previous editor
        // reads. Attribute a late outcome to the command that actually ran.
        let sent = status == .pasteDispatched || status == .pasteUnconfirmed
        guard current || sent else { return }
        // An opt-in during the clipboard wait can't enable earlier activity.
        // Both recorders also check the current preferences.
        if reporting.usage && sent {
            recordDiscovery(.pasteDispatched)
            if status == .pasteUnconfirmed { recordDiscovery(.pasteUnconfirmed) }
        }
        reportDiagnostic(.paste, pasteDiagnostic(status, attempted: attempted, detail: detail),
                         take: take, duration: duration, destination: destination, allowAutomatic: reporting.errors)
    }

    private func pasteDiagnostic(_ status: DeliveryStatus, attempted: Bool, detail: PasteFailureDetail?) -> DiagnosticReason {
        if !attempted { return .disabled }
        if let detail, let reason = DiagnosticReason(rawValue: detail.rawValue) { return reason }
        switch status {
        case .pasteDispatched: return .dispatched
        case .pasteUnconfirmed: return .pasteUnconfirmed
        case .copyAvailable: return .pasteUnavailable
        case .targetChanged: return .targetChanged
        case .fieldUnverified: return .fieldUnverified
        case .unsafeField: return .unsafeField
        case .accessibilityMissing: return .accessibilityMissing
        }
    }

    // MARK: dictation loop

    private func startRecording(destination: DictationDestination, configuration: DictationCapture?) {
        guard isListening, !isRecording, pausedUntil == nil, !meetingOperation,
              !meetingStore.isRecording, !meetingStore.isTranscribing, !meetingStore.isFinalizing else { return }
        guard canBegin(configuration) else { return }
        // The hotkey captures configuration before its main-queue callback. An
        // Off choice, model change, or stop must not revive that older take.
        if let captured = configuration?.settings {
            guard captured.backend == settings.backend,
                  captured.cleanupModelOverride == settings.cleanupModelOverride,
                  captured.whisperModel == settings.whisperModel else { return }
        }
        dictationTask?.cancel()
        dictationTask = nil
        dictationGeneration += 1
        isWorking = false
        cancelLiveDictation()
        prepareTake(destination: destination, configuration: configuration)
        pressTime = Date()
        do {
            try audio.start()
            lastError = nil
            isRecording = true
            recordDiscovery(.dictationStarted)
            hud.setMaxSeconds(maxRecordingSeconds)
            hud.setShowChip(shouldShowHotkeyChip)
            hud.show(.recording(hotkey: settings.hotkey))
            if !startLiveDictation(configuration), streamPartials || settings.liveTranscript {
                startPartialStream()
            }
            maxRecordTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(self?.maxRecordingSeconds ?? 300))
                if !Task.isCancelled { self?.stopAndProcess() }  // finish + insert, never drop audio
            }
        } catch {
            log.error("audio start failed: \(error.localizedDescription)")
            reportDiagnostic(.capture, .microphoneUnavailable)
            lastError = "Microphone unavailable"
            hud.show(.error(.microphone))
        }
    }

    private func canBegin(_ capture: DictationCapture?) -> Bool {
        guard (capture?.privateMode ?? privateMode) == privateMode else { return false }
        if privateMode && !settings.autoPaste {
            hud.show(.recovery("Private dictation needs Paste automatically."), autoHideAfter:2)
            return false
        }
        return true
    }

    private func cancelLiveDictation() {
        router.cancel()
        routerConsent = nil
        localProgress = LocalSpeechProgress()
        muse.cancel()
    }

    private func startLiveDictation(_ configuration: DictationCapture?) -> Bool {
        if privateMode {
            hud.setModeLabel("Private · On Mac")
            return true
        }
        if settings.didOnboard, !streamPartials, !settings.settingsLoadFailed,
           let captured = configuration?.routerConsent, router.consent == captured, muse.consent == nil {
            routerConsent = captured
            hud.setModeLabel("OpenRouter · After release")
            return true
        }
        guard let id = take?.id, settings.didOnboard, !streamPartials, !settings.settingsLoadFailed,
              let token = configuration?.museConsent else { return false }
        let started = muse.begin(id: id, captured: token, frames: audio.streamFrames) { [weak self] text in
            guard let self, self.isRecording, self.lifecycle.isCurrent(id),
                  self.settings.liveTranscript && self.settings.echoInsertedText else { return }
            self.hud.updateLiveTail(text)
        }
        if started { hud.setModeLabel("Meta · Live") }
        return started
    }

    private func prepareTake(destination: DictationDestination, configuration: DictationCapture?) {
        recoverProduced()
        lastRecognizedText = nil
        let id = lifecycle.begin()
        let snapshot = configuration?.settings ?? settings
        let mode = configuration?.mode ?? RewriteRouting.resolve(bundleID: destination.bundleID, settings: snapshot)
        let style = configuration?.style ?? snapshot.style
        // Bind the editor for destinations that require the original field.
        let startDestination = destination.captureFocusedFieldAtStart()
        take = Take(id: id, destination: startDestination, settings: snapshot, mode: mode, style: style,
            context: profileStore.promptFragment + dictionaryStore.promptFragment + snippetHints())
        modeSummary = snapshot.backend == .none ? "Raw transcript — rewriting off" : mode.label
        hud.setModeLabel(modeSummary)
    }

    private func stopAndProcess() {
        guard isRecording else { return }
        isRecording = false
        maxRecordTask?.cancel()
        partialTask?.cancel()
        partialTask = nil
        let samples = audio.stop()
        if privateMode { audio.discard() }
        else { tools.start(seconds: Double(samples.count) / 16_000) }
        let elapsed = Date().timeIntervalSince(pressTime)
        lastSpeechSeconds = elapsed
        guard !samples.isEmpty else {
            if elapsed >= minSpeakSeconds { reportDiagnostic(.capture, .noAudio, duration: elapsed) }
            muse.cancel(); hud.hide(); return
        }
        // Released too soon to catch speech — nudge to keep talking, don't transcribe.
        guard elapsed >= minSpeakSeconds else {
            muse.cancel()
            hud.show(.tooShort)
            return
        }
        reportDiagnostic(.capture, .ok, duration: elapsed)
        lastSamples = privateMode ? [] : samples
        hud.show(.transcribing)
        guard let original = take else { muse.cancel(); return }
        muse.finish(sampleCount: samples.count)
        // A failed release check stays blocked even if the app returns later.
        let released = Take(id: original.id, destination: original.destination.validatedAtRelease(),
            settings: original.settings, mode: original.mode, style: original.style, context: original.context)
        take = released
        lastTake = privateMode ? nil : released
        let generation = dictationGeneration
        let selection = modelSelectionGeneration
        isWorking = true
        dictationTask = Task { await process(samples, take: released, generation: generation, selection: selection) }
    }

    /// Keep one preview in flight. In longer takes the HUD only displays
    /// the tail, so refresh it less often and skip unchanged audio.
    private func startPartialStream() {
        partialTranscript = nil
        partialTask?.cancel()
        guard !privateMode, let id = take?.id,
              LocalModel(rawValue: settings.whisperModel)?.showsLivePreview != false else { return }
        partialTask = Task { [weak self] in
            var frame = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(frame < 8 * 16_000 ? 300 : 750))
                guard let self, !Task.isCancelled, self.isRecording, self.lifecycle.isCurrent(id),
                      self.streamPartials || (self.settings.liveTranscript && self.settings.echoInsertedText) else { return }
                let language = self.take.map(self.speechLanguage) ?? self.settings.language
                guard let buffer = self.audio.preview(after: &frame, from: self.localProgress.previewStart),
                      let text = await self.transcriber.partial(buffer, language: language),
                      !text.isEmpty, !Task.isCancelled, self.isRecording, self.lifecycle.isCurrent(id),
                      self.streamPartials || (self.settings.liveTranscript && self.settings.echoInsertedText) else { continue }
                if self.streamPartials {
                    self.partialTranscript = text
                } else {
                    self.localProgress.observe(text, samples: buffer, end: frame, language: language)
                }
                if self.settings.liveTranscript && self.settings.echoInsertedText {
                    self.hud.updateLiveTail(text)
                }
            }
        }
    }

    private func retryLastTranscription() {
        guard !isRecording, !lastSamples.isEmpty, let original = lastTake else { return }
        recordDiscovery(.dictationRetried)
        cancelLiveDictation() // Retry always uses the full recording locally.
        recoverProduced()
        lastRecognizedText = nil
        let retry = Take(id: lifecycle.begin(), destination: original.destination, settings: original.settings,
            mode: original.mode, style: original.style, context: original.context)
        take = retry
        dictationGeneration += 1
        hud.show(.transcribing)
        let generation = dictationGeneration
        let selection = modelSelectionGeneration
        dictationTask?.cancel()
        let samples = lastSamples
        tools.start(seconds: Double(samples.count) / 16_000)
        isWorking = true
        dictationTask = Task { await process(samples, take: retry, generation: generation, selection: selection) }
    }

    private func process(_ samples: [Float], take: Take, generation: Int, selection: Int) async {
        guard lifecycle.isCurrent(take.id), generation == dictationGeneration, selection == modelSelectionGeneration else { return }
        isWorking = true
        defer { if lifecycle.isCurrent(take.id) { isWorking = false } }
        let transcriptionStarted = ProcessInfo.processInfo.systemUptime
        // Observe unusually long recognition without cancelling slow but valid takes.
        let threshold = max(90.0, Double(samples.count) / 8_000)
        let watchdog = Task {
            guard !self.privateMode else { return }
            try? await Task.sleep(for: .seconds(threshold))
            guard !Task.isCancelled, self.lifecycle.isCurrent(take.id) else { return }
            self.reportDiagnostic(.transcription, .transcriptionStillRunning, take: take,
                                  duration: ProcessInfo.processInfo.systemUptime - transcriptionStarted)
        }
        defer { watchdog.cancel() }
        do {
            if privateMode {
                await privateResult(samples, take: take)
                return
            }
            let capturedRouter = routerConsent
            let hadLiveStream = muse.hasActiveStream(for: take.id)
            let live: String?
            if let capturedRouter {
                live = await router.transcribe(samples, captured: capturedRouter)
            } else {
                live = await muse.finalText(for: take.id)
            }
            guard lifecycle.isCurrent(take.id), !Task.isCancelled else { return }
            let raw: String
            if let live {
                raw = live
            } else {
                let progress = localProgress
                raw = try await progress.finish(samples) { audio in
                    try await self.transcriber.transcribe(audio, language: self.speechLanguage(take))
                }
            }
            watchdog.cancel()
            guard lifecycle.isCurrent(take.id), !Task.isCancelled else {
                lifecycle.recover(raw, operation: take.id, notice: "Cancelled — raw transcript ready to copy in History", appName: take.destination.appName)
                return
            }
            let speechEngine = live == nil ? "local" : (capturedRouter == nil ? "meta" : "openrouter")
            let transcriptionDuration = ProcessInfo.processInfo.systemUptime - transcriptionStarted
            guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                reportDiagnostic(.transcription, .emptyTranscription, take: take, duration: transcriptionDuration, engine: speechEngine)
                hud.show(.tooShort); return
            }
            if live == nil && (capturedRouter != nil || hadLiveStream) {
                reportDiagnostic(.transcription, .cloudFallback, take: take, duration: transcriptionDuration,
                                 engine: capturedRouter != nil ? "openrouter" : "meta")
            }
            reportDiagnostic(.transcription, .ok, take: take, duration: transcriptionDuration, engine: speechEngine)
            if take.settings.shareAnalytics { recordDiscovery(.transcriptionCompleted) }
            tools.recognized()
            let engine = live == nil ? "On Mac" : (capturedRouter == nil ? "Meta" : "OpenRouter")
            lastRecognizedText = raw // Current ASR result; delivery/completion remains separate.
            producedRaw = (take.id, raw, take.destination.appName)
            let destination = take.destination
            guard lifecycle.isCurrent(take.id), !Task.isCancelled else { return }
            if let expansion = snippetStore.match(raw) {
                let ready = preparedForDelivery(expansion, source:engine, cloud:live != nil, snippet:true)
                await deliver(ready, take: take, destination: destination, label: "Snippet expansion")
                return
            }
            let cloudEpoch = cloudGate.epoch
            let cleanupStarted = ProcessInfo.processInfo.systemUptime
            let outcome: RewriteOutcome
            if take.settings.backend == .none || take.settings.backend != settings.backend ||
                take.settings.cleanupModelOverride != settings.cleanupModelOverride {
                outcome = RewriteOutcome(text: raw, reason: .off)
            } else {
                hud.show(.cleaning)
                outcome = await RewriteEngine.run(raw, style: take.style, context: take.context,
                    mode: take.mode, provider: CleanupFactory.make(take.settings))
            }
            guard lifecycle.isCurrent(take.id), !Task.isCancelled else { return }
            let usableOutcome = take.settings.backend == settings.backend &&
                take.settings.cleanupModelOverride == settings.cleanupModelOverride
                ? outcome : RewriteOutcome(text: raw, reason: .off)
            if usableOutcome.reason != .cancelled {
                let reason = usableOutcome.reason.flatMap { DiagnosticReason(rawValue: $0.rawValue) } ??
                    (usableOutcome.reason == .off ? .disabled : .ok)
                reportDiagnostic(.cleanup, reason, take: take,
                                 duration: ProcessInfo.processInfo.systemUptime - cleanupStarted, engine: speechEngine)
            }
            let label: String
            if let reason = usableOutcome.reason, reason != .off {
                let issue = RewriteRecoveryIssue(backend: take.settings.backend, reason: reason, paused: reason.pausesCloud)
                label = "\(issue.title) — raw transcript"
            } else {
                label = usableOutcome.reason == .off ? "Raw transcript" : take.mode.label
            }
            let source = live != nil ? engine + " · " : (muse.message == nil && capturedRouter == nil ? "" : "On Mac · ")
            let ready = preparedForDelivery(usableOutcome.text, source:engine, cloud:live != nil)
            await deliver(ready, take: take, destination: destination, label: source + label)
            if let reason = usableOutcome.reason {
                handleRewriteFailure(reason, backend: take.settings.backend, epoch: cloudEpoch, takeID: take.id)
            }
        } catch {
            guard lifecycle.isCurrent(take.id), !Task.isCancelled else { return }
            log.error("dictation failed") // Provider errors may contain dictated text; never log them.
            if !(error is CancellationError) {
                reportDiagnostic(.transcription, transcriptionDiagnostic(error), take: take,
                                 duration: ProcessInfo.processInfo.systemUptime - transcriptionStarted)
            }
            if case WhistleError.unsupportedLanguage = error {
                lastError = WhistleError.unsupportedLanguage.localizedDescription
            } else {
                lastError = "Dictation failed — audio available for Retry"
            }
            hud.show(.error(.timeout))
        }
    }

    /// A recovery window cannot take focus until the guarded raw paste/Copy
    /// transaction finishes. A stale provider failure cannot override a newer
    /// key, selected provider, or cancelled take.
    private func handleRewriteFailure(_ reason: RewriteFailure, backend: Backend, epoch: Int, takeID: UUID) {
        guard backend != .none, reason != .off, reason != .cancelled else { return }
        let superseded = !lifecycle.isCurrent(takeID) || Task.isCancelled
        guard !superseded || (backend.needsAPIKey && reason.pausesCloud &&
            lifecycle.pending.contains(where: { $0.id == takeID })) else { return }
        let issue: RewriteRecoveryIssue
        if backend.needsAPIKey {
            preserveActiveTakeDuringCloudTransition = superseded && (isRecording || isWorking)
            defer { preserveActiveTakeDuringCloudTransition = false }
            guard let cloudIssue = cloudGate.failDuringRewrite(reason, backend: backend, epoch: epoch,
                                                               settings: &settings) else { return }
            issue = cloudIssue
        } else {
            guard settings.backend == backend else { return }
            let paused = reason == .unavailable
            if paused {
                settings.backend = .none
                settings.pausedCloudBackend = nil
                settings.pausedCloudReason = nil
            }
            issue = RewriteRecoveryIssue(backend: backend, reason: reason, paused: paused)
        }
        // One-take rewrite fallbacks already delivered the original words.
        // Only a paused backend has a recovery action worth interrupting dictation for.
        guard issue.paused else { return }
        settings.save()
        rewriteIssue = issue
        onRecoveryIssue?(issue)
    }

    private func deliver(_ text: String, take: Take, destination: DictationDestination, label: String) async {
        guard lifecycle.isCurrent(take.id), !Task.isCancelled else { return }
        let onboarding = streamPartials || !take.settings.didOnboard
        let currentTake = { self.lifecycle.isCurrent(take.id) && !Task.isCancelled }
        let copyAllowed = take.settings.copyToClipboard && settings.copyToClipboard
        var copied = false
        var savedWhileWaiting = false
        var showedDispatch = false
        let canDeliver = {
            currentTake() && (!savedWhileWaiting || self.lifecycle.pending.contains { $0.id == take.id })
        }
        let status: DeliveryStatus
        let pasteStarted = ProcessInfo.processInfo.systemUptime
        let attempted = take.settings.autoPaste && settings.autoPaste
        let reporting = (take.settings.shareAnalytics && settings.shareAnalytics, DictationDiagnostics.shared.enabled)
        var pasteDetail: PasteFailureDetail?
        if attempted {
            status = await Paster.deliver(text, allowClipboard: { copyAllowed && self.settings.copyToClipboard },
                to: destination, isCurrent: { canDeliver() && self.settings.autoPaste },
                keepOnClipboard: copyAllowed, shouldKeep: { self.settings.copyToClipboard },
                onCopy: { copied = true }, onExtendedWait: {
                    guard !onboarding, currentTake() else { return }
                    showedDispatch = true
                    self.hud.show(.result(tail: "\(label) — paste dispatched"),
                                  autoHideAfter: HUDPresentationPolicy.dwell(for: .routineReceipt))
                }, onWait: { delivered in
                    guard !onboarding, !savedWhileWaiting, currentTake() else { return }
                    // Save once after dispatch or while queued, including when
                    // the editor has not yet acknowledged direct input.
                    savedWhileWaiting = true
                    self.producedRaw = nil
                    self.lifecycle.recover(text, operation: take.id, notice: label,
                                           appName: destination.appName, delivering: true)
                    self.completePending(take.id, updateTranscript: false, delivered: delivered)
                }, onFailure: { pasteDetail = $0 })
        } else { status = .copyAvailable }
        // Never replace a newer copy made since Fn-down.
        if copyAllowed && !copied && status != .pasteDispatched {
            copied = Paster.copy(text, expectedClipboard: destination.clipboardVersion,
                isCurrent: { canDeliver() && self.settings.copyToClipboard })
        }
        let notice: String
        switch status {
        case .pasteDispatched:
            notice = copied ? "\(label) — paste dispatched · copied to clipboard"
                : copyAllowed ? "\(label) — paste dispatched" : "Text inserted · \(label)"
        case .pasteUnconfirmed:
            notice = copied ? "Check the editor. If missing, press ⌘V."
                            : "Check the editor. If missing, copy from History."
        case .copyAvailable:
            notice = copied ? "Dictation copied to clipboard. Paste with ⌘V." : "Dictation ready to copy in History."
        case .targetChanged:
            notice = copied ? "Dictation copied to clipboard — focus changed."
                            : "Copy from History — focus changed."
        case .fieldUnverified:
            notice = copied ? "Editor unverified. Paste with ⌘V."
                            : "Copy from History — editor unverified."
        case .unsafeField:
            notice = copied ? "Paste blocked. Dictation copied to clipboard."
                            : "Copy from History — paste blocked for this field."
        case .accessibilityMissing:
            notice = copied ? "Paste with ⌘V. Allow Accessibility in System Settings."
                            : "Copy from History. Allow Accessibility in System Settings."
        }
        let current = currentTake()
        let pasteDuration = ProcessInfo.processInfo.systemUptime - pasteStarted
        defer {
            // The built-in onboarding preview intentionally has no input field.
            let preview = onboarding && destination.bundleID == "app.openvoiceflow"
            // The row may already have been saved while we waited for the
            // editor. Keep the original failure even after a successful Copy.
            if attempted && !onboarding && status != .pasteDispatched {
                let issue = pasteDetail?.rawValue ?? pasteDiagnostic(status, attempted: true, detail: nil).rawValue
                historyStore.notePasteIssue(issue, for: take.id)
            }
            if !preview || (status != .fieldUnverified && status != .unsafeField) {
                recordPasteOutcome(status, attempted: attempted, detail: pasteDetail, take: take,
                                   destination: destination, current: current, reporting: reporting, duration: pasteDuration)
            }
        }
        let delivered = status == .pasteDispatched || copied
        if savedWhileWaiting {
            guard let result = lifecycle.finishDelivery(take.id, notice: notice) else {
                // The user edited or removed this entry during the wait.
                // Don't offer Copy for stale text or hide a newer recording.
                if current { partialTranscript = nil; hud.hide() }
                return
            }
            if current { pasteLastID = take.id }
            if delivered && !result.completed {
                completePending(take.id, updateTranscript: current)
            } else if current && delivered {
                lastTranscript = text
            }
        } else if delivered || (!onboarding && current) {
            lifecycle.recover(text, operation: take.id, notice: notice, appName: destination.appName)
            if current && !onboarding { pasteLastID = take.id }
            completePending(take.id, updateTranscript: current, delivered: delivered)
        }
        guard current else { return }
        producedRaw = nil
        lastError = nil
        partialTranscript = nil
        if showedDispatch && status == .pasteDispatched && !copied { return }
        if !onboarding && attempted && status != .pasteDispatched {
            hud.show(.recovery(notice), autoHideAfter: HUDPresentationPolicy.dwell(for: .copyRequired))
        } else {
            hud.show(.result(tail: onboarding && !delivered ? "Speech recognized" : notice),
                     autoHideAfter: HUDPresentationPolicy.dwell(for: delivered ? .routineReceipt : .copyRequired))
        }
    }

    func historyCopied(_ id: UUID) {
        completePending(id, updateTranscript: true)
    }

    private func completePending(_ id: UUID, updateTranscript: Bool, delivered: Bool = true) {
        // A blocked paste is still a finished dictation. Replaying it must never duplicate History.
        let text: String
        if let result = lifecycle.markRecorded(id) {
            let words = result.text.split(whereSeparator: \.isWhitespace).count
            let saved = historyStore.record(app: result.appName, text: result.text, words: words, id: result.id,
                                            delivered: delivered)
            if take?.id == id { reportDiagnostic(.history, saved ? .ok : .historyWriteFailed) }
            guard delivered else { return }
            text = result.text
        } else {
            guard delivered, let recovered = historyStore.acknowledgeDelivery(id) else { return }
            text = recovered
        }
        _ = lifecycle.markCompleted(id)
        usageCounters.record(.dictationCompleted) // Existing local aggregate, including offline/opt-out.
        markFirstSuccess()
        if settings.shareAnalytics { analyticsClient.syncIfDue(controller: self) }
        if updateTranscript { lastTranscript = text }
    }

    /// The last five words of a result, ellipsised when truncated; this is
    /// transcription feedback, not proof of insertion. Falls back to a count
    /// when the user has asked not to have their text echoed.
    static func tail(of text: String, words: Int, echo: Bool) -> String {
        guard echo else { return words == 1 ? "1 word" : "\(words.grouped) words" }
        let parts = text.split(whereSeparator: \.isWhitespace)
        guard parts.count > 5 else { return parts.joined(separator: " ") }
        return "…" + parts.suffix(5).joined(separator: " ")
    }

    /// Stamp the two "first time" dates once, on the first recorded Copy or
    /// paste dispatch (which does not independently prove insertion).
    private func markFirstSuccess() {
        var changed = false
        if settings.firstUseDate == nil {
            // Home reads "…since <month>" off this date against an all-time
            // word total, and an upgrade install arrives with months of daily
            // totals already on disk. Stamping today would credit every one of
            // those words to this minute. Backdate to the first day anything
            // was actually dictated; only a genuinely new install has none.
            settings.firstUseDate = historyStore.firstDictationDay ?? Date()
            changed = true
        }
        if settings.hotkeyLearnedAt == nil { settings.hotkeyLearnedAt = Date(); changed = true }
        if changed { settings.save() }
    }

    /// The chip is a reminder, and a reminder that never leaves is furniture:
    /// show it for 7 days from when the hotkey was learned, then never.
    private var shouldShowHotkeyChip: Bool {
        guard let learned = settings.hotkeyLearnedAt else { return true }
        return Date() < learned.addingTimeInterval(7 * 24 * 60 * 60)
    }

    /// Tell the LLM to echo a snippet trigger verbatim so match() can expand it
    /// even after cleanup rewording (mirrors get_snippets_prompt_fragment).
    private func snippetHints() -> String {
        let triggers = snippetStore.snippets.map { "  - \"\($0.trigger)\"" }
        guard !triggers.isEmpty else { return "" }
        return "\n\nVoice snippets — if the user says EXACTLY one of these triggers "
            + "(and nothing else meaningful), output the trigger unchanged:\n"
            + triggers.joined(separator: "\n")
    }
}
