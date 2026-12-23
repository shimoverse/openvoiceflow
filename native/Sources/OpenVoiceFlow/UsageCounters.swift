import Foundation

/// Local, aggregate "which parts of the app get used" counters.
///
/// This is the in-app half of the website's page/CTA analytics: it answers
/// which panes people open and which features they actually reach for, so a
/// feature nobody opens can be found without guessing. It deliberately cannot
/// answer anything else.
///
/// The shape is the point. A counter is a name and a number — `pane.history`,
/// 42. There is no event log, no timestamps, no ordering, and no payload, so
/// there is nothing here that could reconstruct a session, and nothing that
/// could contain dictated text, a snippet, a dictionary entry, or a profile
/// even by accident: the names are compile-time constants in `Event`, and
/// `record` takes one of those, never a caller-supplied string.
///
/// Counters live in Application Support like every other local store and are
/// only ever transmitted by `AnalyticsClient`, under the same Settings ▸
/// Privacy ▸ "Share anonymous usage & leaderboard rank" switch as the rest of
/// the payload. Off means they stay on the Mac; they are still counted, so the
/// Home pane can show local usage without asking the network anything.
@MainActor
final class UsageCounters: ObservableObject {
    /// Every counter this app can emit. A closed set, so the wire format is
    /// reviewable in one place and the server can reject anything unknown.
    enum Event: String, CaseIterable {
        // Panes — the app's equivalent of a page view.
        case paneHome = "pane.home"
        case paneHistory = "pane.history"
        case paneMeetings = "pane.meetings"
        case panePersonalize = "pane.personalize"
        case paneSettings = "pane.settings"
        case paneLeaderboard = "pane.leaderboard"

        // Personalize tabs, which are panes in all but name.
        case tabDictionary = "tab.dictionary"
        case tabSnippets = "tab.snippets"
        case tabStyles = "tab.styles"
        case tabProfile = "tab.profile"

        // Features and calls to action — what people actually press.
        case appLaunched = "action.app_launched"
        case activeDay = "action.active_day"
        case newInstallOpened = "action.new_install_opened"
        case onboardingStarted = "action.onboarding_started"
        case onboardingPermissions = "action.onboarding_permissions"
        case onboardingModel = "action.onboarding_model"
        case onboardingFirstDictation = "action.onboarding_first_dictation"
        case onboardingPayoff = "action.onboarding_payoff"
        case dictationStarted = "action.dictation_started"
        // Nonempty speech results and paste commands are separate. Unread
        // temporary pastes are a subset of dispatches. Neither proves insertion.
        case transcriptionCompleted = "action.transcription_completed"
        case pasteDispatched = "action.paste_dispatched"
        case pasteUnconfirmed = "action.paste_unconfirmed"
        case dictationCompleted = "action.dictation_completed"
        case dictationRetried = "action.dictation_retried"
        case pasteLastRequested = "action.paste_last_requested"
        case speechModelChanged = "action.speech_model_changed"
        case dictationPaused = "action.dictation_paused"
        case dictationResumed = "action.dictation_resumed"
        case meetingRecordRequested = "action.meeting_record_requested"
        case meetingRecordingStarted = "action.meeting_recording_started"
        case meetingRecordingStopped = "action.meeting_recording_stopped"
        case meetingRecordingPaused = "action.meeting_recording_paused"
        case meetingRecordingResumed = "action.meeting_recording_resumed"
        case meetingAudioImported = "action.meeting_audio_imported"
        case meetingTranscriptionRequested = "action.meeting_transcription_requested"
        case meetingNotesRequested = "action.meeting_notes_requested"
        case meetingNotesCopied = "action.meeting_notes_copied"
        case meetingNotesExported = "action.meeting_notes_exported"
        case meetingConversationCopied = "action.meeting_conversation_copied"
        case meetingDeleted = "action.meeting_deleted"
        case meetingPlayed = "action.meeting_played"
        case historyFavorited = "action.history_favorited"
        case historyEdited = "action.history_edited"
        case historyDeleted = "action.history_deleted"
        case historySearched = "action.history_searched"
        case dictionaryEntryDeleted = "action.dictionary_entry_deleted"
        case snippetDeleted = "action.snippet_deleted"
        case settingsHotkeyChanged = "action.settings_hotkey_changed"
        case settingsLanguageChanged = "action.settings_language_changed"
        case settingsPasteChanged = "action.settings_paste_changed"
        case settingsClipboardChanged = "action.settings_clipboard_changed"
        case settingsSoundChanged = "action.settings_sound_changed"
        case settingsDockChanged = "action.settings_dock_changed"
        case settingsLoginChanged = "action.settings_login_changed"
        case settingsUpdatesChanged = "action.settings_updates_changed"
        case settingsLiveTranscriptChanged = "action.settings_live_transcript_changed"
        case settingsRewriteModeChanged = "action.settings_rewrite_mode_changed"
        case modelsCompared = "action.models_compared"
        case reportProblemOpened = "action.report_problem_opened"
        case historyCopied = "action.history_copied"
        case historyCleared = "action.history_cleared"
        case dictionaryEntryAdded = "action.dictionary_entry_added"
        case snippetAdded = "action.snippet_added"
        case styleApplied = "action.style_applied"
        case knowMeInterviewStarted = "action.know_me_interview_started"
        case knowMeInterviewFinished = "action.know_me_interview_finished"
        case cleanupBackendChanged = "action.cleanup_backend_changed"
        case updateChecked = "action.update_checked"
        case versionHistoryOpened = "action.version_history_opened"
        case feedbackOpened = "action.feedback_opened"
        case feedbackSent = "action.feedback_sent"
        case leaderboardNameChanged = "action.leaderboard_name_changed"
        case onboardingCompleted = "action.onboarding_completed"
        case shareOpened = "action.share_opened"
        case referralLinkShared = "action.referral_link_shared"
        // Discovery actions are only counted while sharing is enabled.
        case offerShown = "action.parakeet_offer_shown"
        case offerAccepted = "action.parakeet_offer_accepted"
        case offerDeclined = "action.parakeet_offer_declined"
        case offerActivated = "action.parakeet_offer_activated"
        case offerFailed = "action.parakeet_offer_failed"
        case bellOpened = "action.discovery_bell_opened"
        case itemOpened = "action.discovery_update_opened"
        case markAllRead = "action.discovery_mark_all_read"
        case tipOpened = "action.discovery_tip_opened"
        case modelsOpened = "action.discovery_models_opened"
        case pasteOpened = "action.discovery_paste_opened"
        case performanceOpened = "action.discovery_performance_opened"
        case dictionaryOpened = "action.discovery_dictionary_opened"
        case csatShown = "action.csat_shown"
        case csatDismissed = "action.csat_dismissed"
        case csatSubmitted = "action.csat_submitted"
        // Aggregate lifecycle counts only; no rating, comment or timestamp.
        case csatPromptShown = "csat_prompt_shown"
        case csatPromptDismissed = "csat_prompt_dismissed"
        case csatSubmitAttempted = "csat_submit_attempted"
        case csatSubmitSucceeded = "csat_submit_succeeded"
        case csatSubmitFailed = "csat_submit_failed"
    }

    private static let fileName = "usage_counters.json"
    private var file: AppSupport.GuardedFile
    var storageFailed: Bool { file.failed }
    var onRecord: ((Event) -> Void)?

    /// Lifetime totals, keyed by `Event.rawValue`. Lifetime rather than
    /// per-session so a dropped or throttled sync can never lose a count: each
    /// upload replaces the previous one with a superset.
    @Published private(set) var counts: [String: Int]

    init(counts: [String: Int]? = nil, directory: URL = AppSupport.dir) {
        var file = AppSupport.GuardedFile(url: directory.appending(path: Self.fileName))
        let loaded = file.load([String: Int].self)
        self.file = file
        self.counts = counts ?? loaded ?? [:]
    }

    /// Bump a counter. Cheap and non-throwing by design — call sites are UI
    /// actions, and analytics must never be able to break one.
    func record(_ event: Event) {
        counts[event.rawValue, default: 0] += 1
        persist()
        onRecord?(event)
    }

    /// Pane and tab views arrive on every re-render of a SwiftUI selection, so
    /// callers use this to count a visit only when the destination changed.
    func recordIfChanged(_ event: Event, from previous: Event?) {
        guard previous != event else { return }
        record(event)
    }

    /// The wire payload: names and totals only, and only counters that moved.
    var payload: [String: Int] {
        counts.filter { $0.value > 0 }
    }

    /// Settings ▸ Privacy ▸ "Delete my leaderboard data" clears the server
    /// copy; this clears the local one, so a user who wants to be forgotten
    /// doesn't have the next sync re-upload the same lifetime totals.
    func reset() {
        counts = [:]
        persist()
    }

    private func persist() {
        file.save(counts)
    }
}
