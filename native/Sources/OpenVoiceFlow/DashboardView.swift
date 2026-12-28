import AppKit
import SwiftUI


/// The dashboard window — design phase 03 (design sources in git history).
///
/// A fixed sidebar and a flexible content pane. Stats celebrate outcomes
/// (words and time back) rather than engagement.
struct DashboardView: View {
    @ObservedObject var controller: AppController
    // Observe the stores directly so pane edits refresh live.
    @ObservedObject private var history: HistoryStore
    @ObservedObject private var dictionary: DictionaryStore
    @ObservedObject private var snippets: SnippetStore
    @ObservedObject private var styleStore: StyleStore
    @ObservedObject private var profileStore: ProfileStore
    @ObservedObject private var analyticsClient: AnalyticsClient
    @ObservedObject private var usageCounters: UsageCounters
    @ObservedObject private var analyticsIdentity: AnalyticsIdentityStore
    // Observe the updater so the "Check for updates now" CTA re-enables when a
    // background check finishes.
    @ObservedObject private var updater = UpdaterController.shared
    @ObservedObject private var crashReports = CrashReporter.shared
    @ObservedObject private var diagnostics = DictationDiagnostics.shared
    @State private var pane: Pane = .home
    @State private var personalizeTab: PersonalizeTab = .dictionary
    @State private var settingsTab: SettingsTab = .dictation
    @State private var guide: LocalModel?
    @State private var showInterview = false
    private enum FeedbackRoute: String, Identifiable {
        case feedback, problem
        var id: String { rawValue }
    }
    @State private var feedbackRoute: FeedbackRoute?
    @State private var showShare = false
    @StateObject private var discovery = DiscoveryState()
    @State private var showNews = false
    @State private var showParakeetOffer = false
    @State private var offeredThisActivation = false
    @State private var discoveryTarget: DiscoveryItem?
    @ObservedObject private var modelPreparation: ModelPreparationStatus
    @State private var apiKeyDraft = ""       // mirrors the Keychain key for the selected backend
    @State private var loadedAPIKey = ""     // prevents a programmatic refresh from retesting the key
    @State private var cloudModelDraft = ""
    @FocusState private var apiKeyFocused: Bool
    @AppStorage(DestinationAccess.cursorPasteKey) private var pasteAtCursor = DestinationAccess.cursorPasteDefault
    @State private var expandedFirstWords = false
    @State private var showDeleteHistory = false
    @State private var searchHistory = ""
    @State private var favoritesOnly = false
    @State private var editingEntry: HistoryEntry?
    @State private var deletingEntry: HistoryEntry?
    @State private var revisionFailed = false
    @State private var showDeleteLeaderboard = false
    @State private var leaderboardNameDraft: String
    @State private var leaderboardNameValidationError: String?
    @State private var isRefreshingLeaderboard = false
    @AppStorage("hasWelcomedLeaderboardRank") private var hasWelcomedLeaderboardRank = false
    @State private var showRankWelcome = false
    @State private var analyticsPersistenceError = false
    @StateObject private var copyFeedback = HistoryCopyFeedback()
    @FocusState private var leaderboardNameFocused: Bool
    // Live TCC statuses for the Settings permissions card. Polled (not
    // event-driven) because a grant can land in System Settings while this
    // window stays key — see Permission.watch.
    @State private var permissionStatus: [Permission: Permission.Status] = [:]
    @State private var permissionWatch: Task<Void, Never>?
    /// Checked when Home appears; drives the squeezed-out-icon banner.
    @State private var menuBarIconVisible = true
    /// The satisfaction card (CsatView) in the bottom-right corner. Eligibility is decided
    /// on window appearance or app reactivation — see CsatPrompt.
    @State private var showCsat = false
    @State private var csatImpressionRecorded = false
    @State private var confettiStartedAt: Date?
    @Environment(\.controlActiveState) private var windowState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(controller: AppController) {
        self.controller = controller
        self.modelPreparation = controller.modelPreparation
        self.history = controller.historyStore
        self.dictionary = controller.dictionaryStore
        self.snippets = controller.snippetStore
        self.styleStore = controller.styleStore
        self.profileStore = controller.profileStore
        self.analyticsClient = controller.analyticsClient
        self.usageCounters = controller.usageCounters
        self.analyticsIdentity = controller.analyticsIdentity
        self._leaderboardNameDraft = State(initialValue: controller.analyticsIdentity.identity.displayName)
        self._cloudModelDraft = State(initialValue: controller.settings.cleanupModelOverride)
    }

    enum Pane: String, CaseIterable {
        case home = "Home"
        case history = "History"
        case meetings = "Meetings"
        /// Dictionary, Snippets, and Styles used to be three sidebar rows for
        /// one job — teach the app something once. Now they're tabs inside
        /// this single pane.
        case personalize = "Personalize"
        case settings = "Settings"
        case leaderboard = "Leaderboard"

        var symbol: String {
            switch self {
            case .home: return "house.fill"
            case .history: return "clock.arrow.circlepath"
            case .meetings: return "person.2.fill"
            case .personalize: return "slider.horizontal.3"
            case .settings: return "gearshape.fill"
            case .leaderboard: return "trophy.fill"
            }
        }
    }

    /// The destinations merged into the Personalize pane.
    enum PersonalizeTab: String, CaseIterable, Identifiable, Hashable {
        case dictionary = "Dictionary"
        case snippets = "Snippets"
        case styles = "Styles"
        case knowMe = "Know Me"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .dictionary: return "book.closed"
            case .snippets: return "text.quote"
            case .styles: return "paintbrush"
            case .knowMe: return "person.crop.circle"
            }
        }

        var caption: String {
            switch self {
            case .dictionary: return "Words I keep getting wrong. Fix them once."
            case .snippets: return "Say the short thing, get the long thing."
            case .styles: return "How you sound, per app."
            case .knowMe: return "Teach cleanup your names, jargon, and voice."
            }
        }
    }

    private var dark: Bool { scheme == .dark }
    private var ink: Color { dark ? DT.inkDark : DT.inkLight }
    private var ink2: Color { dark ? DT.ink2Dark : DT.ink2Light }
    private var card: Color { dark ? DT.cardDark : DT.cardLight }
    private var hair: Color { dark ? .white.opacity(0.09) : .black.opacity(0.08) }
    private var fill: Color { dark ? .white.opacity(0.06) : .black.opacity(0.05) }
    private var accent: Color { DT.emberWave }
    private var linkInk: Color { dark ? DT.emberDark : DT.emberLight }
    private var blueInk: Color { dark ? Color(hex: 0x8EBAEC) : Color(hex: 0x456A95) }
    private var violetInk: Color { dark ? Color(hex: 0xCFA8EB) : Color(hex: 0x795998) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().overlay(hair)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, 26)
                .padding(.horizontal, 30)
                .background(dark ? DT.winDark : DT.winLight)
        }
        .frame(minWidth: 1000, minHeight: 768)
        .overlay(alignment: .bottomTrailing) {
            if showCsat {
                CsatView(controller: controller) {
                    withAnimation(reduceMotion ? nil : DT.snap) { showCsat = false }
                }
                .onAppear {
                    // Eligibility checks never move the clock. Count/stamp only
                    // when the card actually joins the visible window.
                    guard !csatImpressionRecorded else { return }
                    csatImpressionRecorded = true
                    controller.settings.csatNextPromptAt = CsatPrompt.nextPrompt(afterShownAt: Date())
                    controller.settings.save()
                    usageCounters.record(.csatPromptShown)
                    usageCounters.record(.csatShown)
                }
                .padding(20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay {
            if let confettiStartedAt, !reduceMotion {
                ConfettiBurst(startedAt: confettiStartedAt)
                    .task(id: confettiStartedAt) {
                        try? await Task.sleep(for: .seconds(ConfettiBurst.duration))
                        if !Task.isCancelled { self.confettiStartedAt = nil }
                    }
            }
        }
        .sheet(isPresented: $showParakeetOffer) {
            ParakeetOfferView(canSwitch: controller.parakeetOfferContext().canSwitch,
                              accept: tryParakeet, decline: keepWhisper)
                .onAppear {
                    guard NSApp.isActive, controller.parakeetOfferContext().canSwitch else {
                        showParakeetOffer = false
                        return
                    }
                    offeredThisActivation = true
                    if discovery.recordOfferShown() { controller.recordDiscovery(.offerShown) }
                }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if !showParakeetOffer { offeredThisActivation = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .csatCelebrate)) { _ in
            // Celebration is not worth a motion trigger.
            guard !reduceMotion else { return }
            confettiStartedAt = Date()
        }
        .onChange(of: controller.showModelGuide, initial: true) { _, requested in
            guard requested else { return }
            controller.showModelGuide = false
            showParakeetOffer = false
            showNews = false
            settingsTab = .speech
            pane = .settings
            guide = LocalModel(rawValue: controller.settings.whisperModel) ?? .turbo
        }
        // Re-probe the appcast whenever the window comes back, so the footer
        // reflects a release published since the app launched.
        .onAppear {
            updater.refreshUpdateStatus()
            offerCsatIfDue()
            // The window opens on Home without a selection change, so count
            // that visit here or Home would look like the least-used pane.
            usageCounters.record(DashboardView.event(for: pane))
            if pane == .personalize {
                usageCounters.record(DashboardView.event(for: personalizeTab))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            offerCsatIfDue()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            offerCsatIfDue()
        }
        // Counted on change rather than on render: a pane's body re-runs for
        // any state it reads, and a visit is a navigation, not a redraw.
        .onChange(of: pane) { previous, current in
            usageCounters.recordIfChanged(
                DashboardView.event(for: current), from: DashboardView.event(for: previous)
            )
            // Entering Personalize shows a tab immediately, and that tab's own
            // onChange does not fire because the selection did not change.
            // Without this the default tab is the only one never counted on
            // arrival, which reads as "nobody uses Dictionary".
            if current == .personalize {
                usageCounters.record(DashboardView.event(for: personalizeTab))
            }
        }
        .onChange(of: personalizeTab) { previous, current in
            usageCounters.recordIfChanged(
                DashboardView.event(for: current), from: DashboardView.event(for: previous)
            )
        }
    }

    /// Panes and tabs map to counter names here, in one place, so a renamed
    /// case can't silently split one metric into two.
    static func event(for pane: Pane) -> UsageCounters.Event {
        switch pane {
        case .home: return .paneHome
        case .history: return .paneHistory
        case .meetings: return .paneMeetings
        case .personalize: return .panePersonalize
        case .settings: return .paneSettings
        case .leaderboard: return .paneLeaderboard
        }
    }

    /// Show the satisfaction card when CsatPrompt says the person has used
    /// the app enough to have an opinion, and never over a take in progress.
    /// Only a visible, active dashboard is an opportunity; never open it
    /// automatically or restart the clock merely because eligibility was checked.
    private func offerCsatIfDue() {
        guard !showCsat, NSApp.isActive,
              NSApp.keyWindow?.isVisible == true,
              NSApp.keyWindow?.title == "OpenVoiceFlow",
              NSApp.keyWindow?.attachedSheet == nil, NSApp.modalWindow == nil,
              !showParakeetOffer, !offeredThisActivation, !showNews, guide == nil,
              !showInterview, feedbackRoute == nil, !showShare, !showDeleteHistory,
              editingEntry == nil, deletingEntry == nil, !showDeleteLeaderboard,
              !analyticsPersistenceError, !controller.showModelGuide,
              controller.settings.didOnboard, !controller.settings.settingsLoadFailed,
              !controller.streamPartials, !modelPreparation.preparing, !updater.isBusy(),
              !NSApp.windows.contains(where: { $0.isVisible && $0.title == "Welcome to OpenVoiceFlow" })
        else { return }
        // The upgrade recommendation takes priority over the rating card.
        // Neither prompt can open a dashboard or interrupt a take.
        if pane == .home, discovery.shouldOffer(controller.parakeetOfferContext()) {
            showParakeetOffer = true
            return
        }
        // The old aggregate count proves an accepted response; an old
        // next-prompt date alone could be a dismissal. Persist migration once.
        if controller.settings.csatSubmittedAt == nil,
           let migrated = CsatPrompt.confirmedSubmissionAt(
               submittedAt: nil,
               legacySubmitCount: usageCounters.counts[UsageCounters.Event.csatSubmitted.rawValue] ?? 0,
               legacyNextPromptAt: controller.settings.csatNextPromptAt
           ) {
            controller.settings.csatSubmittedAt = migrated
            controller.settings.save()
        }
        #if DEBUG
        let forced = ProcessInfo.processInfo.arguments.contains("-ovf-force-csat")
        #else
        let forced = false
        #endif
        guard forced || CsatPrompt.shouldShow(
            now: Date(),
            firstUseDate: controller.settings.firstUseDate,
            dictationsCompleted: usageCounters.counts[UsageCounters.Event.dictationCompleted.rawValue] ?? 0,
            nextPromptAt: controller.settings.csatNextPromptAt,
            submittedAt: controller.settings.csatSubmittedAt
        ) else { return }
        guard !controller.isRecording, !controller.isWorking else { return }
        csatImpressionRecorded = false
        withAnimation(reduceMotion ? nil : DT.snap) { showCsat = true }
    }

    static func event(for tab: PersonalizeTab) -> UsageCounters.Event {
        switch tab {
        case .dictionary: return .tabDictionary
        case .snippets: return .tabSnippets
        case .styles: return .tabStyles
        case .knowMe: return .tabProfile
        }
    }

    private func keepWhisper() {
        showParakeetOffer = false
        discovery.markRead(.parakeet)
        controller.recordDiscovery(.offerDeclined)
    }

    private func tryParakeet() {
        guard controller.parakeetOfferContext().canSwitch else { return }
        showParakeetOffer = false
        discovery.markRead(.parakeet)
        controller.recordDiscovery(.offerAccepted)
        settingsTab = .speech
        pane = .settings
        discoveryTarget = .parakeet
        controller.modelPreparation.choose(LocalModel.parakeet.id, controller: controller, fromOffer: true)
    }

    private var newsBell: some View {
        DiscoveryBell(discovery: discovery, presented: $showNews,
                      opened: { controller.recordDiscovery(.bellOpened) },
                      expanded: { item in
                          if item.version == nil { controller.recordDiscovery(.tipOpened) }
                          else { controller.recordDiscovery(.itemOpened) }
                      },
                      navigate: openDiscoveryItem,
                      markedAll: { controller.recordDiscovery(.markAllRead) })
    }

    private func openDiscoveryItem(_ item: DiscoveryItem) {
        switch item {
        case .history:
            searchHistory = ""
            favoritesOnly = false
            pane = .history
            discoveryTarget = nil
        case .compare, .parakeet:
            controller.recordDiscovery(.modelsOpened)
            settingsTab = .speech
            pane = .settings
            discoveryTarget = .compare
        case .paste:
            controller.recordDiscovery(.pasteOpened)
            settingsTab = .paste
            pane = .settings
            discoveryTarget = .paste
        case .dictionary:
            controller.recordDiscovery(.dictionaryOpened)
            personalizeTab = .dictionary
            pane = .personalize
            discoveryTarget = .dictionary
        case .performance:
            controller.recordDiscovery(.performanceOpened)
            pane = .home
            discoveryTarget = .performance
        case .relaunch: break
        }
    }

    // MARK: sidebar

    private func sidebarTint(_ item: Pane) -> Color {
        switch item {
        case .home, .leaderboard: return linkInk
        case .history: return blueInk
        case .meetings: return dark ? DT.moss : DT.mossLight
        case .personalize: return violetInk
        case .settings: return ink2
        }
    }

    private func sidebarTip(_ item: Pane) -> String? {
        if item == .personalize, dictionary.entries.isEmpty, discovery.isUnread(.dictionary) {
            return "Add names and tricky spellings to your Dictionary. See the bell for tips."
        }
        if item == .settings, controller.pasteShortcut == .off, discovery.isUnread(.paste) {
            return "Choose a shortcut for Paste last dictation. See the bell for tips."
        }
        return nil
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                RingGlyph(size: 22)
                Text("OpenVoiceFlow").font(.system(size: 13, weight: .bold)).foregroundStyle(ink)
                Spacer(minLength: 0)
                newsBell
            }
            .padding(.bottom, 14)
            .padding(.top, 34)  // room for traffic lights

            ForEach(Pane.allCases, id: \.self) { item in
                SidebarRow(title: item.rawValue, symbol: item.symbol, tint: sidebarTint(item),
                           selected: pane == item, tip: sidebarTip(item)) {
                    pane = item
                }
            }

            Divider().padding(.horizontal, 10).padding(.vertical, 8)
            SidebarRow(title: "Feedback", symbol: "bubble.left.and.bubble.right", tint: violetInk) {
                usageCounters.record(.feedbackOpened)
                feedbackRoute = .feedback
            }
            .sheet(item: $feedbackRoute) { route in
                FeedbackView(controller: controller, onDismiss: { feedbackRoute = nil }, reportProblem: route == .problem)
            }

            SidebarRow(title: "Share", symbol: "square.and.arrow.up", tint: blueInk) {
                usageCounters.record(.shareOpened)
                showShare = true
            }
            .sheet(isPresented: $showShare) {
                ShareView(controller: controller, onDismiss: { showShare = false })
            }

            Spacer()

            versionFooter
                .padding(.bottom, 12)
        }
        .padding(.horizontal, 10)
        .frame(width: 212)
        .background(dark ? DT.sideDark : DT.sideLight)
    }

    // MARK: sidebar footer (version + update state)
    //
    // A check is always one click away, including with automatic checks off.
    // Only a completed appcast result can claim the running version is current.

    @ViewBuilder private var versionFooter: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button("Report a problem") {
                usageCounters.record(.reportProblemOpened)
                usageCounters.record(.feedbackOpened)
                feedbackRoute = .problem
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(ink2)
            .help("Send a problem report with optional technical details")
            .padding(.bottom, 5)
            HStack(spacing: 6) {
                Circle()
                    .fill(updater.updateAvailable ? accent : updater.hasCheckedForUpdates ? DT.moss : ink2.opacity(0.5))
                    .frame(width: 6, height: 6)
                Text("v\(updater.appVersion) · \(updateStatusLabel)")
                    .font(.system(size: 11)).foregroundStyle(ink2)
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if updater.progress != nil {
                    Button("Show update details") { updater.showUpdateProgress() }
                } else {
                    Button("Check for updates") {
                        usageCounters.record(.updateChecked)
                        updater.checkForUpdates()
                    }
                    .disabled(!updater.canCheckForUpdates || updater.status.isChecking)
                    if updater.updateAvailable {
                        Button("Update") { updater.installAvailableUpdate() }
                            .disabled(!updater.canCheckForUpdates)
                            .help(updater.availableVersion.map { "Update to v\($0)" } ?? "Update")
                    }
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(dark ? DT.emberDark : DT.emberLight)
            Text(updater.status.lastSuccessfulCheckAt.map {
                "Last checked \($0.formatted(date: .abbreviated, time: .shortened))"
            } ?? "Never checked")
                .font(.system(size: 10))
                .foregroundStyle(ink2)
        }
        .padding(.horizontal, 10)
    }

    private var updateStatusLabel: String {
        if let progress = updater.progress { return progress.label }
        if updater.status.isChecking { return "Checking…" }
        switch updater.status.result {
        case .available: return "Update available"
        case .current: return "Up to date"
        case .noCompatibleUpdate: return "No compatible update"
        case .failed: return "Check failed"
        case .unverified: return "Not verified"
        }
    }

    // MARK: content router

    @ViewBuilder private var content: some View {
        Group {
            if pane == .meetings {
                // Meetings owns its library/detail scroll views. An outer
                // ScrollView gives them unbounded height and hides navigation.
                MeetingsView(controller: controller, store: controller.meetingStore)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            switch pane {
                            case .home: home
                            case .history: historyPane
                            case .meetings: EmptyView()
                            case .personalize: personalizePane
                            case .settings: settingsPane
                            case .leaderboard: leaderboardPane
                            }
                        }
                        .padding(.bottom, 30)
                    }
                    .task(id: discoveryTarget) {
                        guard let target = discoveryTarget else { return }
                        // Let the destination pane attach its cards before scrolling.
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(target == .compare ? .parakeet : target, anchor: .top)
                        if target == .compare {
                            guide = LocalModel(rawValue: controller.settings.whisperModel) ?? .turbo
                        }
                        discoveryTarget = nil
                    }
                }
            }
        }
        .sheet(isPresented: $showInterview) {
            KnowMeInterview(controller: controller)
        }
        // The first-words card is the one thing a user is likely to miss, so it
        // is a separate, explicit choice rather than collateral damage.
        .confirmationDialog("Delete every dictation from this Mac?",
                            isPresented: $showDeleteHistory, titleVisibility: .visible) {
            Button("Delete, keep my first words") {
                if !history.historyLoadFailed && !history.historyWriteFailed && !history.storageFailed {
                    history.clearAll(keepingFirst: true)
                    usageCounters.record(.historyCleared)
                }
            }
            Button("Delete everything", role: .destructive) {
                if !history.historyLoadFailed && !history.historyWriteFailed && !history.storageFailed {
                    history.clearAll(keepingFirst: false)
                    usageCounters.record(.historyCleared)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("History, stats and the per-app breakdown are cleared. Your first dictation can be kept.")
        }
    }

    private func paneTitle(_ title: String, _ subtitle: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 22, weight: .bold)).kerning(-0.4).foregroundStyle(ink)
            if let subtitle {
                Text(subtitle).font(.system(size: 12.5)).foregroundStyle(ink2)
            }
        }
    }

    // MARK: Home
    //
    // The greeting held the largest type on the pane and said nothing, and four
    // equal stat cards meant no card was the point. What replaces them is one
    // number worth looking at, the user's own first sentence, and where their
    // words actually go.

    private var home: some View {
        return VStack(alignment: .leading, spacing: 14) {
            if !menuBarIconVisible { squeezedIconBanner }
            if let warning = localStorageWarning { storageBanner(warning) }
            HomeCardRow(minimumHeight: 256, rightWidth: 300) {
                timeBackCard
            } right: {
                firstWordsCard
            }

            PerformanceCard(tools: controller.tools)
                .id(DiscoveryItem.performance)
                .help("Time from releasing the shortcut until text is ready, before paste.")
            weekChart

            HomeCardRow(minimumHeight: 214, rightWidth: nil) {
                whereYouDictateCard
            } right: {
                recentCard
            }
        }
        .padding(.top, 8)
        .onAppear { menuBarIconVisible = HelloCallout.iconIsVisible }
    }

    private var localStorageWarning: String? {
        if history.historyWriteFailed || history.historyLoadFailed {
            return "History couldn't be safely loaded or saved. Original files were kept; new takes may need recovery. Open Settings › Privacy + Updates › Reveal in Finder and don't delete the files."
        }
        if controller.settings.settingsLoadFailed {
            return "Preferences couldn't be read. Sharing is off and changes won't save until the local file is recovered. Keep the files in Settings › Privacy + Updates › Reveal in Finder."
        }
        if analyticsIdentity.storageFailed || usageCounters.storageFailed {
            return "Leaderboard identity or usage counters couldn't be saved. Sharing is paused; keep the original files in Settings › Privacy + Updates › Reveal in Finder."
        }
        if history.storageFailed || profileStore.storageFailed || dictionary.storageFailed
            || snippets.storageFailed || styleStore.storageFailed {
            return "Some local data couldn't be read or saved. Usage totals or personalization may be incomplete; changes to affected files won't save. Keep the files in Settings › Privacy + Updates › Reveal in Finder."
        }
        return nil
    }

    private func storageBanner(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(DT.destructive)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10).fill(DT.destructive.opacity(0.08)))
    }

    /// macOS hides the leftmost menu-bar items when the bar runs out of room
    /// (the notch makes this routine on laptops), and no app can claim
    /// priority — the user's ⌘-drag is the only lever. So when our icon has
    /// been squeezed out, say so and hand them the lever, instead of leaving
    /// "the waveform vanished" a mystery.
    private var squeezedIconBanner: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "menubar.arrow.up.rectangle")
                .font(.system(size: 16))
                .foregroundStyle(DT.warnAmber)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text("Your menu bar is full, so macOS is hiding the waveform.")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                Text("Your shortcut still works. Hold ⌘ and drag menu bar icons to make room for the waveform.")
                    .font(.system(size: 12)).foregroundStyle(ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(DT.warnAmber.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DT.warnAmber.opacity(0.35)))
    }

    /// Row 1 left — the one number on the pane worth the largest type.
    private var timeBackCard: some View {
        let minutes = history.totalMinutes
        return VStack(alignment: .leading, spacing: 0) {
            eyebrow("TIME BACK", color: ink2)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if minutes >= 60 {
                    heroNumber(minutes / 60); heroUnit("h")
                    heroNumber(minutes % 60); heroUnit("m")
                } else {
                    heroNumber(minutes); heroUnit("m")
                }
            }
            .padding(.top, 10)

            Text(timeBackSentence)
                .font(.system(size: 14.5))
                .lineSpacing(8)  // line-height 1.55
                .foregroundStyle(ink2)
                .frame(maxWidth: 340, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)

            Spacer()

            Rectangle().fill(hair).frame(height: 1)
            HStack(spacing: 16) {
                footnote(history.totalWords == 1 ? "1 word" : "\(history.totalWords.grouped) words")
                footnoteDot
                footnote(history.entries.count == 1 ? "1 take" : "\(history.entries.count.grouped) takes")
                if history.streak > 0 {
                    footnoteDot
                    // Demoted on purpose: a streak card creates an obligation,
                    // and as a footnote it cannot visibly break.
                    footnote(history.streak == 1 ? "1 day running" : "\(history.streak.grouped) days running")
                }
            }
            .padding(.top, 15)
        }
        .padding(.horizontal, 24).padding(.vertical, 22)
        .background(cardBackground)
    }

    private func heroNumber(_ value: Int) -> some View {
        Text("\(value)")
            .font(.system(size: DT.heroNumberSize, weight: .bold))
            .kerning(DT.heroNumberKerning)
            .foregroundStyle(ink)
    }

    private func heroUnit(_ unit: String) -> some View {
        Text(unit).font(.system(size: 26, weight: .semibold)).foregroundStyle(ink2)
    }

    /// "Two working days you didn't spend typing, since March." — the honest
    /// version degrades gracefully when there is nothing to report yet.
    private var timeBackSentence: String {
        let minutes = history.totalMinutes
        guard minutes > 0 else {
            return "Hold \(controller.settings.hotkey.glyph) anywhere and talk. This is where the time you get back shows up."
        }
        var sentence: String
        let workingDays = Double(minutes) / (60 * 8)
        if workingDays >= 1 {
            let rounded = (workingDays * 10).rounded() / 10
            let label = rounded == 1 ? "One working day" : "\(Self.spelled(rounded)) working days"
            sentence = "\(label) you didn't spend typing"
        } else {
            sentence = "Time you didn't spend typing"
        }
        if let since = controller.settings.firstUseDate {
            sentence += ", since \(Self.monthName(since))"
        }
        return sentence + "."
    }

    private static func spelled(_ value: Double) -> String {
        let words = ["", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"]
        if value == value.rounded(), Int(value) < words.count { return words[Int(value)] }
        return String(format: "%.1f", value)
    }

    private static func monthName(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMMM"
        return f.string(from: date)
    }

    /// Row 1 right — the user's own first sentence, kept forever.
    @ViewBuilder private var firstWordsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Moss, the one non-ember accent on the pane.
            eyebrow("YOUR FIRST WORDS", color: dark ? DT.moss : DT.mossLight)
            if let first = history.firstEntry {
                let words = Text(first.text)
                    .font(.system(size: 15, weight: .medium))
                    .lineSpacing(5)
                    .foregroundStyle(ink)
                if expandedFirstWords {
                    words.fixedSize(horizontal: false, vertical: true).padding(.top, 12)
                    Button("Show less") { expandedFirstWords = false }
                        .buttonStyle(.plain).foregroundStyle(linkInk).padding(.top, 6)
                } else {
                    ViewThatFits(in: .vertical) {
                        words.fixedSize(horizontal: false, vertical: true)
                        VStack(alignment: .leading, spacing: 6) {
                            words.lineLimit(4)
                            Button("Show more") { expandedFirstWords = true }
                                .buttonStyle(.plain).foregroundStyle(linkInk)
                        }
                    }
                    .frame(maxHeight: 130, alignment: .topLeading)
                    .padding(.top, 12)
                }
                Spacer()
                Text("\(Self.stamp(first.timestamp)) · in \(first.app)")
                    .font(.system(size: 11.5)).foregroundStyle(ink3)
            } else {
                Text("Your first saved dictation will appear here.")
                    .font(.system(size: 13)).foregroundStyle(ink2)
                    .padding(.top, 12)
                Spacer()
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "d MMMM, h:mm a"
        return f.string(from: date)
    }

    /// Row 3 left — where the words actually go. Hidden until there are two apps
    /// to compare, because a single 100% bar says nothing.
    @ViewBuilder private var whereYouDictateCard: some View {
        let dist = history.appDistribution
        if dist.count >= 2 {
            let top = Array(dist.prefix(4))
            VStack(alignment: .leading, spacing: 0) {
                Text("Where you dictate")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(ink)
                GeometryReader { geo in
                    HStack(spacing: 1.5) {
                        ForEach(Array(top.enumerated()), id: \.offset) { i, row in
                            Rectangle()
                                .fill(DT.emberWave.opacity(1 - Double(i) * 0.13))
                                .frame(width: max(geo.size.width * row.fraction, 2))
                        }
                        if top.reduce(0.0, { $0 + $1.fraction }) < 0.999 {
                            Rectangle().fill(dark ? .white.opacity(0.10) : .black.opacity(0.10))
                        }
                    }
                }
                .frame(height: 10)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .padding(.top, 14)

                VStack(spacing: 12) {
                    ForEach(Array(top.enumerated()), id: \.offset) { i, row in
                        HStack(spacing: 10) {
                            AppIdentityLabel(
                                name: row.app, iconSize: 24, spacing: 10, ringFraction: row.fraction,
                                ringColor: DT.emberWave.opacity(1 - Double(i) * 0.13),
                                trackColor: hair
                            )
                            .font(.system(size: 12.5)).foregroundStyle(ink)
                            Spacer()
                            Text("\(Int((row.fraction * 100).rounded()))%")
                                .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(ink)
                        }
                        .help("\(row.app) — \(Int((row.fraction * 100).rounded()))% of your dictation, "
                              + "≈\(HistoryStore.minutes(fromWords: row.words))m of typing given back")
                    }
                }
                .padding(.top, 14)
                Spacer()
            }
            .padding(.horizontal, 20).padding(.vertical, 20)
            .background(cardBackground)
        }
    }

    /// Row 3 right — three takes, then the privacy line pinned to the bottom.
    private var recentCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Recent").font(.system(size: 13, weight: .bold)).foregroundStyle(ink)
                Spacer()
                Button("See all") { pane = .history }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5)).foregroundStyle(linkInk)
            }
            if history.historyLoadFailed || history.historyWriteFailed || history.storageFailed {
                historyWarning.padding(.top, 12)
            }
            if history.entries.isEmpty && !history.historyLoadFailed && !history.historyWriteFailed && !history.storageFailed {
                Text("Nothing yet.")
                    .font(.system(size: 13)).foregroundStyle(ink2)
                    .padding(.top, 12)
            } else if !history.entries.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(history.entries.prefix(3).enumerated()), id: \.element.id) { i, entry in
                        HStack(spacing: 10) {
                            Text(entry.timestamp, format: .dateTime.hour().minute())
                                .font(.system(size: 11)).foregroundStyle(ink2)
                                .frame(width: 46, alignment: .leading)
                            AppIdentityLabel(name: entry.app, iconSize: 16, spacing: 5)
                                .font(.system(size: 10, weight: .bold)).foregroundStyle(ink2)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 5).fill(fill))
                            Text(entry.text)
                                .font(.system(size: 12.5)).foregroundStyle(ink)
                                .lineLimit(1).truncationMode(.tail)
                            Spacer()
                        }
                        .padding(.vertical, 9)
                        if i < min(2, history.entries.count - 1) {
                            Rectangle().fill(hair).frame(height: 1)
                        }
                    }
                }
                .padding(.top, 6)
            }
            Spacer()
            Text("Stored on this Mac. Audio is discarded the moment it's transcribed.")
                .font(.system(size: 11)).foregroundStyle(ink3)
        }
        .padding(.horizontal, 20).padding(.vertical, 20)
        .background(cardBackground)
    }

    // MARK: card chrome

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: DT.rCard).fill(card)
            .overlay(RoundedRectangle(cornerRadius: DT.rCard).strokeBorder(hair))
    }

    private func eyebrow(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .kerning(0.77)  // 0.07em
            .foregroundStyle(color)
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(ink2)
    }

    private var footnoteDot: some View {
        Circle().fill(ink3).frame(width: 3, height: 3)
    }

    private var ink3: Color { dark ? DT.ink2Dark : DT.ink2Light }

    /// This week, in minutes returned rather than words dictated.
    private var weekChart: some View {
        let values = history.minutesLastWeek
        let peak = max(values.max() ?? 1, 1)
        let letters = Self.weekLetters()
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("This week").font(.system(size: 13, weight: .bold)).foregroundStyle(ink)
                Text("minutes returned per day").font(.system(size: 11)).foregroundStyle(ink2)
                Spacer()
                Text(Self.hoursMinutes(values.reduce(0, +)) + " total")
                    .font(.system(size: 11.5)).foregroundStyle(ink2)
            }
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Array(values.enumerated()), id: \.offset) { i, value in
                    let today = i == values.count - 1
                    VStack(spacing: 4) {
                        Text("\(value)")
                            .font(.system(size: 10.5, weight: today ? .semibold : .regular))
                            .foregroundStyle(today ? linkInk : ink3)
                        UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 2,
                                               bottomTrailingRadius: 2, topTrailingRadius: 6)
                            .fill(today ? DT.emberWave : (dark ? .white.opacity(0.13) : .black.opacity(0.12)))
                            .frame(maxWidth: 52)
                            // 4% floor so a zero day is still a visible tick.
                            .frame(height: max(124 * CGFloat(value) / CGFloat(peak), 124 * 0.04))
                        Text(letters[i])
                            .font(.system(size: 10, weight: today ? .semibold : .regular))
                            .foregroundStyle(today ? ink : ink2)
                    }
                }
            }
            .frame(height: 160)
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.vertical, 18)
        .background(cardBackground)
    }

    /// Day initials ending on today, so the last bar is always "now".
    private static func weekLetters() -> [String] {
        let f = DateFormatter()
        f.dateFormat = "EEEEE"
        return (0..<7).reversed().map { offset in
            let day = Calendar.current.date(byAdding: .day, value: -offset, to: Date()) ?? Date()
            return f.string(from: day)
        }
    }

    private static func hoursMinutes(_ minutes: Int) -> String {
        minutes >= 60
            ? "\((minutes / 60).grouped) h \(String(format: "%02d", minutes % 60)) m"
            : "\(minutes.grouped) m"
    }

    // MARK: History
    //
    // The log holds up to `HistoryStore.maxEntries` takes, and a plain `VStack`
    // inside a `ScrollView` builds every one of them before the first frame —
    // resolving an app icon, laying out a full transcript and materialising a
    // button per row, for hundreds of rows the user cannot see. That is what
    // made opening this tab stall. `LazyVStack` builds the dozen rows that fit
    // on screen and the rest as they scroll into view, which is also what keeps
    // the cold app-icon lookups in `AppIconProvider` (a synchronous Launch
    // Services search for any app that isn't currently running) off the path to
    // that first frame.
    //
    // Rows live in their own `View` so a copy acknowledgement re-renders one
    // row's worth of work rather than the whole log.

    private var historyWarning: some View {
        Text(history.historyWriteFailed
             ? "History needs attention. New takes may not be saved. Open Settings › Privacy + Updates › Reveal in Finder; do not delete the history files."
             : history.historyLoadFailed
                ? "History couldn't be fully loaded. Existing files were left untouched; new takes are saved separately. Open Settings › Privacy + Updates › Reveal in Finder."
                : "Usage totals or first words couldn't be loaded. The original files were kept; totals may be incomplete. Open Settings › Privacy + Updates › Reveal in Finder.")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(DT.destructive)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var historyPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            paneTitle("History", "Search the latest 500 entries on this Mac. Favorites stay when older entries roll off.")
            InterruptedDictations(controller: controller)
            HStack {
                TextField("Search words or apps", text: $searchHistory).textFieldStyle(.roundedBorder)
                    .onChange(of: searchHistory) { previous, current in
                        if previous.isEmpty && !current.isEmpty { usageCounters.record(.historySearched) }
                    }
                Toggle("Favorites", isOn: $favoritesOnly).toggleStyle(.button)
                Button("Report a problem") {
                    usageCounters.record(.feedbackOpened)
                    feedbackRoute = .problem
                }
            }
            .sheet(item: $editingEntry) { entry in
                HistoryEditor(entry: entry) { text, rule in
                    guard history.revise(entry, text: text) else { return false }
                    controller.historyChanged(entry)
                    usageCounters.record(.historyEdited)
                    if let rule, !controller.tools.learn(rule) { revisionFailed = true }
                    return true
                }
            }
            .alert("Delete this dictation?", isPresented: Binding(get:{ deletingEntry != nil },set:{ if !$0 { deletingEntry = nil } }),
                   presenting: deletingEntry) { entry in
                Button("Delete",role:.destructive) {
                    if history.revise(entry, delete:true) {
                        controller.historyChanged(entry)
                        usageCounters.record(.historyDeleted)
                    } else { revisionFailed = true }
                }
                Button("Cancel",role:.cancel) {}
            } message: { _ in Text("This removes the saved text and any matching result. Activity totals stay unchanged.") }
            if revisionFailed {
                Text("Some changes couldn’t be saved. Check local storage and the favorites limit of 499.")
                    .font(.caption).foregroundStyle(DT.destructive)
            }
            if history.historyLoadFailed || history.historyWriteFailed || history.storageFailed { historyWarning }
            if history.entries.isEmpty && !history.historyLoadFailed && !history.historyWriteFailed && !history.storageFailed {
                emptyPanel(
                    title: "Nothing yet.",
                    body: "Hold \(controller.settings.hotkey.glyph) anywhere and say hello.",
                    button: nil
                )
            } else if !history.entries.isEmpty {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let matches = history.matching(searchHistory, favoritesOnly: favoritesOnly)
                    if matches.isEmpty { Text("No matching dictations.").foregroundStyle(.secondary) }
                    ForEach(matches) { entry in
                        HistoryRow(
                            entry: entry,
                            favorite: {
                                revisionFailed = !history.revise(entry, favorite: entry.favorite != true)
                                if !revisionFailed { usageCounters.record(.historyFavorited) }
                            },
                            edit: { editingEntry = entry },
                            delete: { deletingEntry = entry },
                            isCopied: copyFeedback.isCopied(entry.id),
                            copyFailed: copyFeedback.failedEntryID == entry.id,
                            onCopy: {
                                if Paster.copy(entry.text) {
                                    controller.historyCopied(entry.id)
                                    copyFeedback.markCopied(entry.id)
                                    usageCounters.record(.historyCopied)
                                } else {
                                    copyFeedback.markFailed(entry.id)
                                }
                            }
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text("Raw audio is discarded after transcription. Delete everything from Settings › Privacy + Updates.")
                    .font(.system(size: 11)).foregroundStyle(ink2).padding(.top, 6)
            }
        }
    }

    // MARK: Leaderboard
    //
    // The card is a fixed frame on purpose. `api/leaderboard.js` names only
    // devices past a real usage bar and caps the list at five, precisely so the
    // endpoint never hints at the size of the user base — but a card sized to
    // whatever came back hands that number straight back: four rows reads as
    // four users. So `boardSlots` rows always render, and every slot the
    // response doesn't fill is masked.
    //
    // The masking is honest about what it is. A masked slot carries no rank, no
    // name and no total, and the tail fades out instead of ending on a hard
    // edge: it is an ellipsis, not an assertion that some specific person sits
    // there. Nothing here explains the reveal rule either — stating the bar
    // ("named past an hour saved") would have let a reader turn the names they
    // can see back into a population, which is the leak this closes.

    /// Rows the card always draws, named or masked.
    private static let boardSlots = 7

    @ViewBuilder private var leaderboardPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            paneTitle("Leaderboard", "Ranked by time back. Change your name in Settings.")
            if !controller.settings.shareAnalytics {
                emptyPanel(
                    title: "Sharing is off",
                    body: "Turn on \u{201C}Share anonymous usage & leaderboard rank\u{201D} in Settings ▸ Privacy + Updates to join.",
                    button: "Open Settings",
                    action: { settingsTab = .privacy; pane = .settings }
                )
            } else if (isRefreshingLeaderboard || analyticsClient.isLoadingLeaderboard)
                        && analyticsClient.leaderboard == nil {
                emptyPanel(title: "Loading…", body: "Fetching the current standings.", button: nil)
            } else if let error = analyticsClient.leaderboardError ?? analyticsClient.syncError {
                emptyPanel(
                    title: analyticsClient.leaderboardError == nil
                        ? "Leaderboard update failed"
                        : "Leaderboard unavailable",
                    body: error,
                    button: "Try again",
                    action: {
                        Task {
                            await refreshLeaderboard()
                        }
                    }
                )
            } else if let board = analyticsClient.leaderboard {
                if showRankWelcome, let you = board.you {
                    rankWelcome(you.rank)
                        .onChange(of: windowState, initial: true) { _, state in
                            guard state == .key, !hasWelcomedLeaderboardRank else { return }
                            hasWelcomedLeaderboardRank = true
                            if !reduceMotion { confettiStartedAt = Date() }
                        }
                }
                leaderboardCard(board)
            } else {
                emptyPanel(
                    title: "No standings yet",
                    body: "Dictate a bit, then check back — this refreshes automatically.",
                    button: nil
                )
            }
        }
        .task(id: controller.settings.shareAnalytics) {
            guard controller.settings.shareAnalytics else { return }
            await refreshLeaderboard()
        }
        .onDisappear {
            if showRankWelcome { confettiStartedAt = nil }
            showRankWelcome = false
        }
    }

    private func rankWelcome(_ rank: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "trophy.fill")
                .font(.system(size: 20))
                .foregroundStyle(linkInk)
                .frame(width: 42, height: 42)
                .background(linkInk.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("You’re #\(rank.formatted())!")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(ink)
                Text(rank == 1 ? "You’re setting the pace. Keep dictating!" : "Keep climbing, one dictation at a time.")
                    .font(.system(size: 13))
                    .foregroundStyle(ink)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button {
                showRankWelcome = false
                confettiStartedAt = nil
            } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(ink2)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss celebration")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(
            LinearGradient(colors: [linkInk.opacity(0.12), linkInk.opacity(0.03)],
                           startPoint: .leading, endPoint: .trailing),
            in: RoundedRectangle(cornerRadius: DT.rCard)
        )
    }

    @ViewBuilder private func leaderboardCard(_ board: LeaderboardResponse) -> some View {
        let revealed = Array(board.top.prefix(Self.boardSlots))
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(revealed.enumerated()), id: \.offset) { i, row in
                if i > 0 {
                    Rectangle().fill(hair).frame(height: 1).padding(.horizontal, BoardLayout.inset)
                }
                leaderboardRow(rank: row.rank, name: row.displayName, minutes: row.minutesSaved,
                                isYou: board.you?.inTop == true && board.you?.rank == row.rank
                                    && board.you?.displayName == row.displayName)
            }
            MaskedBoardTail(count: Self.boardSlots - revealed.count,
                            leadingDivider: !revealed.isEmpty,
                            hair: hair,
                            tint: maskTint)
            if let you = board.you, !you.inTop {
                HStack {
                    Text("···").font(.system(size: 13, weight: .bold)).foregroundStyle(ink3)
                    Spacer()
                }
                .padding(.vertical, 6).padding(.horizontal, BoardLayout.inset + 4)
                leaderboardRow(rank: you.rank, name: you.displayName, minutes: you.minutesSaved, isYou: true)
            }
        }
        .padding(10)
        .background(cardBackground)
    }

    /// Faint enough to read as a redaction, solid enough not to look broken.
    private var maskTint: Color { dark ? .white.opacity(0.11) : .black.opacity(0.09) }

    private func leaderboardRow(rank: Int, name: String, minutes: Int, isYou: Bool) -> some View {
        HStack(spacing: 12) {
            Text(Self.medal(for: rank) ?? "#\(rank.formatted())")
                .font(.system(size: 13, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(isYou ? linkInk : ink2)
                .fixedSize()
                .frame(minWidth: BoardLayout.rankColumn, alignment: .leading)
            Text(name)
                .font(.system(size: 13, weight: isYou ? .bold : .regular))
                .foregroundStyle(ink)
                .lineLimit(1)
                .help(name)
            if isYou {
                Text("YOU")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(linkInk)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(card, in: RoundedRectangle(cornerRadius: 5))
                    .fixedSize()
            }
            Spacer(minLength: 0)
            Text(Self.hoursMinutes(minutes) + " back")
                .font(.system(size: 12.5, weight: isYou ? .semibold : .medium))
                .foregroundStyle(isYou ? ink : ink2)
                .fixedSize()
        }
        .padding(.horizontal, BoardLayout.inset)
        .padding(.vertical, 11)
        .background(linkInk.opacity(isYou ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 8))
        .padding(.vertical, isYou ? 3 : 0)
    }

    private static func medal(for rank: Int) -> String? {
        switch rank {
        case 1: return "🥇"
        case 2: return "🥈"
        case 3: return "🥉"
        default: return nil
        }
    }

    // MARK: Personalize (Dictionary + Snippets + Styles + Know Me)
    //
    // Dictionary, snippets, styles, and Know Me all teach the app something
    // once. One pane keeps them together as facets of the same job.

    @ViewBuilder private var personalizePane: some View {
        VStack(alignment: .leading, spacing: 16) {
            paneTitle("Personalize", personalizeTab.caption)
                .id(DiscoveryItem.dictionary)
            personalizeTabBar
            personalizeCard
        }
    }

    private var personalizeTabBar: some View {
        HStack(spacing: 4) {
            ForEach(PersonalizeTab.allCases) { tab in
                Button {
                    withAnimation(reduceMotion ? nil : DT.snap) { personalizeTab = tab }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.symbol)
                            .foregroundStyle(personalizeTab == tab ? violetInk : ink2)
                            .accessibilityHidden(true)
                        Text(tab.rawValue)
                            .font(.system(size: 12.5, weight: personalizeTab == tab ? .semibold : .regular))
                            .foregroundStyle(personalizeTab == tab ? ink : ink2)
                        Text("\(personalizeCount(tab))")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(personalizeTab == tab ? .white : ink2)
                            .padding(.horizontal, 5.5).padding(.vertical, 1.5)
                            .background(Capsule().fill(personalizeTab == tab ? DT.emberLight : fill))
                    }
                    .padding(.vertical, 7).padding(.horizontal, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(personalizeTab == tab ? card : .clear)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(personalizeTab == tab ? .isSelected : [])
            }
            Spacer()
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 10).fill(fill))
    }

    private func personalizeCount(_ tab: PersonalizeTab) -> Int {
        switch tab {
        case .dictionary: return dictionary.entries.count
        case .snippets: return snippets.snippets.count
        case .styles: return styleStore.map.count
        case .knowMe: return profileStore.hasProfile ? 1 : 0
        }
    }

    @ViewBuilder private var personalizeCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch personalizeTab {
            case .dictionary: dictionarySection
            case .snippets: snippetsSection
            case .styles: stylesSection
            case .knowMe: knowMe
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .id(personalizeTab)
        .transition(.opacity)
    }

    @ViewBuilder private var dictionarySection: some View {
        CorrectionSettings(tools:controller.tools)
        addRow(placeholder: "Add a word (e.g. WhisperKit)") {
            dictionary.add(word: $0)
            usageCounters.record(.dictionaryEntryAdded)
        }
        if dictionary.entries.isEmpty {
            emptyPanel(title: "No dictionary words yet",
                       body: "Add a name or term you want cleanup to recognize.",
                       button: nil)
        } else {
            ForEach(dictionary.entries) { entry in
                HStack {
                    Text(entry.word).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                    if !entry.aliases.isEmpty {
                        Text("↤ \(entry.aliases.joined(separator: ", "))")
                            .font(.system(size: 11)).foregroundStyle(ink2)
                    }
                    Spacer()
                    Button { dictionary.remove(entry); usageCounters.record(.dictionaryEntryDeleted) } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(ink2)
                    }.buttonStyle(.plain)
                }
                .padding(.vertical, 9)
                .overlay(Rectangle().fill(hair).frame(height: 1), alignment: .top)
            }
        }
    }

    @ViewBuilder private var snippetsSection: some View {
        SnippetAddRow(fill: fill, ink: ink, ink2: ink2, accent: DT.emberLight) { trigger, expansion in
            snippets.add(trigger: trigger, expansion: expansion)
            usageCounters.record(.snippetAdded)
        }
        if snippets.snippets.isEmpty {
            emptyPanel(title: "No snippets yet",
                       body: "Try \"my address\". Then just say it.",
                       button: nil)
        } else {
            ForEach(snippets.snippets) { snip in
                HStack(alignment: .top, spacing: 12) {
                    Text(snip.trigger).font(.system(size: 11, weight: .bold)).foregroundStyle(linkInk)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 6).fill(fill))
                    Text(snip.expansion).font(.system(size: 12.5)).foregroundStyle(ink)
                    Spacer()
                    Button { snippets.remove(snip); usageCounters.record(.snippetDeleted) } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(ink2)
                    }.buttonStyle(.plain)
                }
                .padding(.vertical, 10)
                .overlay(Rectangle().fill(hair).frame(height: 1), alignment: .top)
            }
        }
    }

    /// A one-field add row used by the Dictionary tab.
    private func addRow(placeholder: String, onAdd: @escaping (String) -> Void) -> some View {
        InlineAddField(placeholder: placeholder, fill: fill, ink: ink, accent: DT.emberLight, onAdd: onAdd)
    }

    @ViewBuilder private var stylesSection: some View {
        ForEach(styleStore.map.sorted(by: { $0.key < $1.key }), id: \.key) { app, styleID in
            HStack(spacing: 12) {
                AppIdentityLabel(name: app, iconSize: 30, spacing: 12)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                    .frame(width: 192, alignment: .leading)
                Picker("", selection: styleBinding(for: app)) {
                    Text("Casual").tag("casual")
                    Text("Neutral").tag("default")
                    Text("Formal").tag("formal")
                    Text("Code").tag("code")
                    Text("Email").tag("email")
                }
                .labelsHidden()
                .frame(width: 130)
                Spacer()
            }
            .padding(.vertical, 11)
            .overlay(Rectangle().fill(hair).frame(height: 1), alignment: .top)
        }
        Text("Cleanup uses the frontmost app's style automatically; the menu-bar Style is the fallback.")
            .font(.system(size: 11)).foregroundStyle(ink2)
            .padding(.top, 12)
    }

    private func styleBinding(for app: String) -> Binding<String> {
        Binding(get: { styleStore.map[app] ?? "default" },
                set: {
                    styleStore.map[app] = $0
                    usageCounters.record(.styleApplied)
                })
    }

    // MARK: Know-Me

    private var knowMe: some View {
        VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 14)], spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Profile").font(.system(size: 13, weight: .bold)).foregroundStyle(ink)
                    if profileStore.hasProfile {
                        profileRow("Name", profileStore.profile.name)
                        profileRow("Work", profileStore.profile.occupation)
                        profileRow("People", profileStore.profile.workNames.joined(separator: ", "))
                        profileRow("Jargon", profileStore.profile.technicalTerms.joined(separator: ", "))
                        profileRow("Tone", profileStore.profile.communicationStyle)
                        HStack(spacing: 12) {
                            Button("Re-run interview") {
                                usageCounters.record(.knowMeInterviewStarted)
                                showInterview = true
                            }.buttonStyle(.bordered)
                            Button("Clear") { profileStore.profile = Profile() }
                                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(DT.destructive)
                        }
                        .padding(.top, 4)
                    } else {
                        Text("Add names, terms and tone preferences for cleanup.")
                            .font(.system(size: 12.5)).foregroundStyle(ink2)
                        Button("Run interview (2 min)") {
                            usageCounters.record(.knowMeInterviewStarted)
                            showInterview = true
                        }
                            .buttonStyle(.borderedProminent).tint(DT.emberWave)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(card))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(hair))

                VStack(alignment: .leading, spacing: 8) {
                    Label("How your profile is used", systemImage: "person.text.rectangle")
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(ink)
                    Text("Saved on this Mac. If you use cloud cleanup, your provider receives profile details with your text.")
                        .font(.system(size: 12.5)).foregroundStyle(ink2)
                        .fixedSize(horizontal: false, vertical: true)
                    DisclosureGroup("See an example") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("“um tell priya we should ship the hud on friday”").italic().foregroundStyle(ink2)
                            Text("Priya, let’s ship the HUD on Friday.").fontWeight(.medium).foregroundStyle(ink)
                        }
                        .font(.system(size: 12.5)).padding(.top, 6)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(card))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(hair))
            }
        }
    }

    @ViewBuilder private func profileRow(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Text(label).font(.system(size: 12)).foregroundStyle(ink2).frame(width: 54, alignment: .leading)
                Text(value).font(.system(size: 12.5)).foregroundStyle(ink)
            }
        }
    }

    // MARK: Settings

    static let whisperModels: [(String, String)] = LocalModel.allCases.map { option in
        if option == .whistle { return ("whistle", "Whistle (Beta)") }
        return (option.id, option.name + " · " + option.size)
    }
    // Whisper's standard 99-language multilingual set — shared by tiny, small,
    // medium, and large-v3-turbo, since all four ship the same tokenizer's
    // language tokens. (large-v3 also added Cantonese as an unofficial 100th,
    // but tiny/small/medium have no token for it, so it's left off this
    // shared list.)
    static let languages: [(String, String)] = [
        ("en", "English"),
        ("af", "Afrikaans"), ("sq", "Albanian"), ("am", "Amharic"), ("ar", "Arabic"),
        ("hy", "Armenian"), ("as", "Assamese"), ("az", "Azerbaijani"), ("ba", "Bashkir"),
        ("eu", "Basque"), ("be", "Belarusian"), ("bn", "Bengali"), ("bs", "Bosnian"),
        ("br", "Breton"), ("bg", "Bulgarian"), ("my", "Burmese"), ("ca", "Catalan"),
        ("zh", "Chinese"), ("hr", "Croatian"), ("cs", "Czech"), ("da", "Danish"),
        ("nl", "Dutch"), ("et", "Estonian"), ("fo", "Faroese"), ("fi", "Finnish"),
        ("fr", "French"), ("gl", "Galician"), ("ka", "Georgian"), ("de", "German"),
        ("el", "Greek"), ("gu", "Gujarati"), ("ht", "Haitian Creole"), ("ha", "Hausa"),
        ("haw", "Hawaiian"), ("he", "Hebrew"), ("hi", "Hindi"), ("hu", "Hungarian"),
        ("is", "Icelandic"), ("id", "Indonesian"), ("it", "Italian"), ("ja", "Japanese"),
        ("jw", "Javanese"), ("kn", "Kannada"), ("kk", "Kazakh"), ("km", "Khmer"),
        ("ko", "Korean"), ("lo", "Lao"), ("la", "Latin"), ("lv", "Latvian"),
        ("ln", "Lingala"), ("lt", "Lithuanian"), ("lb", "Luxembourgish"), ("mk", "Macedonian"),
        ("mg", "Malagasy"), ("ms", "Malay"), ("ml", "Malayalam"), ("mt", "Maltese"),
        ("mi", "Maori"), ("mr", "Marathi"), ("mn", "Mongolian"), ("ne", "Nepali"),
        ("no", "Norwegian"), ("nn", "Norwegian Nynorsk"), ("oc", "Occitan"), ("ps", "Pashto"),
        ("fa", "Persian"), ("pl", "Polish"), ("pt", "Portuguese"), ("pa", "Punjabi"),
        ("ro", "Romanian"), ("ru", "Russian"), ("sa", "Sanskrit"), ("sr", "Serbian"),
        ("sn", "Shona"), ("sd", "Sindhi"), ("si", "Sinhala"), ("sk", "Slovak"),
        ("sl", "Slovenian"), ("so", "Somali"), ("es", "Spanish"), ("su", "Sundanese"),
        ("sw", "Swahili"), ("sv", "Swedish"), ("tl", "Tagalog"), ("tg", "Tajik"),
        ("ta", "Tamil"), ("tt", "Tatar"), ("te", "Telugu"), ("th", "Thai"),
        ("bo", "Tibetan"), ("tr", "Turkish"), ("tk", "Turkmen"), ("uk", "Ukrainian"),
        ("ur", "Urdu"), ("uz", "Uzbek"), ("vi", "Vietnamese"), ("cy", "Welsh"),
        ("yi", "Yiddish"), ("yo", "Yoruba"),
    ]
    /// Cleanup options, including raw dictation.
    static let cleanupProviders: [Backend] = [.none, .onDevice, .anthropic, .openai, .groq, .openrouter, .ollama]

    private enum SettingsTab: String, CaseIterable {
        case dictation = "Dictation"
        case paste = "Paste & Clipboard"
        case speech = "Speech"
        case cleanup = "AI Cleanup"
        case privacy = "Privacy + Updates"
    }

    private var settingsPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            paneTitle("Settings")
            Picker("Settings section", selection: $settingsTab) {
                ForEach(SettingsTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Settings section")

            if let warning = localStorageWarning { storageBanner(warning) }
            switch settingsTab {
            case .dictation: dictationSettings
            case .paste: pasteCard
            case .speech: speechSettings
            case .cleanup: cleanupCard
            case .privacy: privacySettings
            }
        }
        .frame(maxWidth: 680, alignment: .leading)
        .onAppear {
            reloadAPIKeyDraft()
            cloudModelDraft = controller.settings.cleanupModelOverride
            permissionWatch = Permission.watch { statuses in
                permissionStatus = statuses
                // A revoked permission is also why the key listener would be
                // down, so the moment the user grants it back, come back to
                // life rather than waiting for a relaunch.
                if !controller.isListening && !controller.isPaused {
                    _ = controller.startListening()
                }
            }
        }
        .onDisappear {
            permissionWatch?.cancel()
            permissionWatch = nil
        }
    }

    private var dictationSettings: some View {
        VStack(alignment: .leading, spacing: 16) {
            permissionsCard
            settingsCard("DICTATION") {
                settingsRow("Hotkey") {
                    Picker("Hotkey", selection: hotkeyBinding) {
                        ForEach(Hotkey.allCases, id: \.self) { key in Text(key.displayName).tag(key) }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 190)
                }
                settingsRow("Max take length") {
                    Picker("Max take length", selection: bind(\.maxRecordingSeconds)) {
                        Text("1 minute").tag(60.0)
                        Text("2 minutes").tag(120.0)
                        Text("5 minutes").tag(300.0)
                        Text("10 minutes").tag(600.0)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 140)
                }
                settingsToggle("Private dictation", isOn: Binding(
                    get: { controller.privateMode }, set: controller.setPrivateMode))
                    .disabled(controller.isRecording || controller.isWorking || controller.replaying)
                settingsHint("Stays on this Mac. Skips cleanup, History, previews and recovery. The clipboard is used only when Copy is on.")
                if controller.privateMode && !controller.settings.autoPaste {
                    settingsHint("To use private dictation, turn on Paste automatically in Paste & Clipboard.", warning: true)
                }
                settingsToggle("Show words as you speak", isOn: bind(\.liveTranscript, event: .settingsLiveTranscriptChanged))
                settingsToggle("Sounds", isOn: bind(\.soundFeedback, event: .settingsSoundChanged))
            }

            settingsCard("GENERAL") {
                settingsToggle("Start when you log in", isOn: launchAtLoginBinding)
                settingsToggle("Show in Dock", isOn: showInDockBinding)
            }
        }
    }

    private var pasteCard: some View {
        let canPaste = controller.settings.autoPaste || controller.pasteShortcut != .off
        return VStack(alignment: .leading, spacing: 16) {
            settingsCard("PASTE") {
                settingsToggle("Paste automatically", isOn: bind(\.autoPaste, event: .settingsPasteChanged))
                if controller.privateMode && !controller.settings.autoPaste {
                    settingsHint("Private dictation needs automatic paste.", warning: true)
                }
                settingsRow("Paste into") {
                    Picker("Paste into", selection: $pasteAtCursor) {
                        Text("Current field").tag(true)
                        Text("Original field only").tag(false)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 190)
                    .disabled(!canPaste)
                }
                if canPaste {
                    settingsHint(pasteAtCursor
                        ? "Keep the field selected until your words appear. Known password fields are skipped. With Copy on, an unidentified field could still be a password field. With Copy off, the field must support direct insertion."
                        : "Skips changed fields, password fields and editors macOS can’t verify.")
                } else {
                    settingsHint("Turn on automatic paste or choose a shortcut below to use this setting.")
                }
                settingsRow("Paste last dictation") {
                    Picker("Paste last dictation", selection: Binding(
                        get: { controller.pasteShortcut }, set: controller.setPasteShortcut)) {
                        ForEach(PasteShortcut.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 140)
                }
                .id(DiscoveryItem.paste)
                if let warning = controller.shortcutWarning {
                    settingsHint(warning, warning: true)
                } else if controller.pasteShortcut == .commandShiftV {
                    settingsHint("⌘⇧V replaces Paste Without Formatting in some apps while listening. Choose Off to release it.")
                } else {
                    settingsHint("Use the shortcut to paste your latest non-private dictation. ⌘V stays unchanged.")
                }
            }

            settingsCard("CLIPBOARD") {
                settingsToggle("Copy finished dictation to clipboard", isOn: clipboardCopyBinding)
                settingsHint("With Copy off, the clipboard stays untouched. If the editor can’t accept direct paste, use History → Copy. Clipboard managers can retain text when Copy is on.")
                settingsDisclosure("Advanced paste options") {
                    Text("With Copy on, ordinary dictation can leave a copy. Private dictation and Paste last dictation use the clipboard temporarily.")
                    Text("Non-private dictation goes to History and may go to your cleanup provider. If a paste fails, use History → Copy.")
                    Divider()
                    settingsToggle("Prepare VS Code accessibility", isOn: bind(\.prepareVSCodeAccessibility))
                        .padding(.horizontal, -16)
                    Text("Off by default. Helps verify the original field in VS Code for automatic paste when Paste automatically is on. Requires existing Accessibility permission and grants no new permission.")
                    Text("May increase VS Code resource use until VS Code exits. Turning this off stops pending preparation but leaves accessibility enabled for other assistive software.")
                }
            }
        }
    }

    private var speechSettings: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard("LIVE DICTATION") {
                SpeechSettings(muse:controller.muse, router:controller.router, tools:controller.tools,
                               localModel:controller.settings.whisperModel, isPrivate:controller.privateMode)
                    .disabled(controller.isRecording || controller.isWorking)
            }

            settingsCard("TRANSCRIPTION — ON THIS MAC") {
                if !controller.privateMode && (controller.muse.consent != nil || controller.router.consent != nil) {
                    Text("For local dictation, set Speech provider to On this Mac.")
                        .font(.callout).foregroundStyle(ink2).padding(.horizontal, 16).padding(.top, 8)
                }
                HStack(spacing: 10) {
                    let activeModel = LocalModel(rawValue: controller.settings.whisperModel)
                    LocalModelIcon(model: activeModel, size: 32)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Speech engine").fontWeight(.medium).foregroundStyle(ink)
                        if let option = activeModel {
                            let preview = option.showsLivePreview ? "Live preview" : "Text after release"
                            let detail = option.usesMLX || option == .whistle ? "Apple Silicon · " + preview : preview
                            Text(detail).font(.caption).foregroundStyle(ink2)
                                .help(option.guidance)
                        }
                    }
                    Spacer(minLength: 4)
                    Button("Compare models") { usageCounters.record(.modelsCompared); guide = LocalModel(rawValue: controller.settings.whisperModel) ?? .turbo }
                        .buttonStyle(.plain).foregroundStyle(linkInk)
                        .help("See recommendations, download sizes and every supported language.")
                    Picker("Local model", selection: whisperModelBinding) {
                        ForEach(whisperModelOptions, id: \.0) { item in
                            let model = LocalModel(rawValue: item.0)
                            Label(item.1, systemImage: model?.symbolName ?? "mic.fill")
                                .tag(item.0)
                                .disabled(model?.available == false)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 298)
                }
                .font(.system(size: 13))
                .padding(.horizontal, 16).padding(.vertical, 12)
                .sheet(item: $guide) { model in
                    ModelGuide(active: controller.settings.whisperModel, language: controller.settings.language,
                               supportedLanguages: Self.supportedLanguages, selected: model) {
                        modelPreparation.choose($0.id, controller: controller)
                    }
                }
                if let message = modelPreparation.message {
                    settingsRow("Model status") {
                        Text(message)
                            .foregroundStyle(modelPreparation.errorDetail == nil ? ink2 : DT.destructive)
                        if let target = modelPreparation.target, target != controller.settings.whisperModel {
                            Text(LocalModel(rawValue: target)?.name ?? target).foregroundStyle(ink2)
                            if modelPreparation.preparing {
                                Button("Cancel") { modelPreparation.cancel() }
                            }
                        }
                        if modelPreparation.canRetry {
                            Button("Try again") {
                                if let target = modelPreparation.target, target != controller.settings.whisperModel {
                                    modelPreparation.retry(controller: controller)
                                } else {
                                    modelPreparation.choose(controller.settings.whisperModel, controller: controller)
                                }
                            }
                            .buttonStyle(.plain).foregroundStyle(linkInk)
                        }
                    }
                    if let detail = modelPreparation.errorDetail {
                        settingsRow("Details") {
                            Text(detail).foregroundStyle(ink2).textSelection(.enabled)
                        }
                    }
                }
                let modelID = controller.settings.whisperModel
                let supported = Self.supportedLanguages(for: modelID)
                settingsRow(supported.count == 1 ? "Language" : "\(supported.count) supported languages") {
                    if modelID == LocalModel.parakeet.id {
                        Text("Automatic detection").foregroundStyle(ink2)
                    } else {
                        let choices = Self.languageOptions(supported, including: controller.settings.language)
                        Picker("Language", selection: bind(\.language, event: .settingsLanguageChanged)) {
                            ForEach(choices, id: \.0) { Text($0.1).tag($0.0) }
                        }
                        .labelsHidden().pickerStyle(.menu).frame(width: 298, alignment: .trailing)
                    }
                }
                if supported.count > 1 {
                    ModelLanguageGrid(languages: supported)
                        .foregroundStyle(ink2)
                        .padding(.horizontal, 16).padding(.bottom, 16)
                }
            }
            .id(DiscoveryItem.parakeet)
        }
    }

    private var privacySettings: some View {
        settingsCard("PRIVACY + UPDATES") {
            settingsRow("Your data") {
                HStack(spacing: 14) {
                    Button("Reveal in Finder") { _ = NSWorkspace.shared.open(AppSupport.dir) }
                        .buttonStyle(.plain).foregroundStyle(linkInk)
                    Button("Delete history…") { showDeleteHistory = true }
                        .buttonStyle(.plain).foregroundStyle(DT.destructive)
                        .disabled(history.historyLoadFailed || history.historyWriteFailed || history.storageFailed)
                }
                .font(.system(size: 12))
            }
            settingsToggle("Show what was typed in the HUD", isOn: bind(\.echoInsertedText))
            settingsToggle("Send crash reports automatically", isOn: Binding(
                get: { crashReports.enabled && !controller.settings.settingsLoadFailed },
                set: { crashReports.setEnabled($0) }
            ))
            .disabled(controller.settings.settingsLoadFailed)
            Text("Helps fix app and speech helper crashes. Sends versions, error codes and code locations. Audio, text, full logs and device IDs stay out of reports.")
                .font(.caption).foregroundStyle(ink2)
                .padding(.horizontal, 16).padding(.bottom, 9)
            settingsToggle("Send dictation error reports automatically", isOn: Binding(
                get: { diagnostics.enabled && !controller.settings.settingsLoadFailed },
                set: { diagnostics.setEnabled($0) }
            ))
            .disabled(controller.settings.settingsLoadFailed)
            Text("Helps fix microphone, transcription, cleanup, paste and History errors. Sends technical details only. Private dictation is excluded.")
                .font(.caption).foregroundStyle(ink2)
                .padding(.horizontal, 16).padding(.bottom, 9)
            settingsToggle("Share anonymous usage & leaderboard rank", isOn: shareAnalyticsBinding)
                .alert("Sharing preference not saved", isPresented: $analyticsPersistenceError) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("Sharing is off for this session, but the change may not survive a restart. Free up disk space or restore write access, then try again.")
                }
            if ProductUsageReporter.available && controller.settings.shareAnalytics {
                settingsRow("Google Analytics") {
                    Picker("Google Analytics", selection: Binding(
                        get: { controller.settings.googleAnalyticsPreference },
                        set: { controller.setGoogleAnalyticsPreference($0) })) {
                        ForEach(Settings.GoogleAnalyticsPreference.allCases, id: \.self) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }.labelsHidden().fixedSize()
                }
                Text("Shares product actions with Google when allowed. Automatic uses the US only. No dictation text, advertising data or persistent Google device ID.")
                    .font(.caption).foregroundStyle(ink2)
                    .padding(.horizontal, 16).padding(.bottom, 9)
            }
            if !controller.settings.shareAnalytics {
                settingsDisclosure("Back up your privacy choice") {
                    Text("Keep OpenVoiceFlow-analytics-opt-out beside the OpenVoiceFlow folder if it exists. Older versions don’t recognize this choice.")
                    Button("Show backup location") { _ = NSWorkspace.shared.open(AppSupport.dir.deletingLastPathComponent()) }
                        .buttonStyle(.plain).foregroundStyle(linkInk)
                }
            }
            if controller.settings.shareAnalytics {
                settingsRow("Leaderboard name") {
                    TextField("Display name", text: $leaderboardNameDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                        .focused($leaderboardNameFocused)
                        .onSubmit { commitLeaderboardName() }
                        .onChange(of: leaderboardNameFocused) { wasFocused, isFocused in
                            if wasFocused && !isFocused { commitLeaderboardName() }
                        }
                }
                if let error = leaderboardNameValidationError ?? analyticsClient.syncError {
                    settingsRow("Leaderboard status") {
                        HStack(spacing: 10) {
                            Text(error).foregroundStyle(DT.destructive)
                            Button("Try again") { syncAndRefreshLeaderboard() }
                                .buttonStyle(.plain).foregroundStyle(linkInk)
                        }
                        .font(.system(size: 11))
                        .frame(maxWidth: 330, alignment: .trailing)
                    }
                }
            }
            settingsRow("Delete my leaderboard data") {
                Button(analyticsClient.isDeleting ? "Deleting…" : "Delete…") {
                    showDeleteLeaderboard = true
                }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(DT.destructive)
                .disabled(analyticsClient.isDeleting)
                .confirmationDialog("Delete my leaderboard data?", isPresented: $showDeleteLeaderboard, titleVisibility: .visible) {
                    Button("Delete leaderboard data", role: .destructive) {
                        controller.productUsage.reset()
                        Task { await analyticsClient.deleteMyData(controller: controller) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This removes your leaderboard entry and resets usage counters. Your dictation history stays on this Mac. Turn off sharing to stay off the leaderboard.")
                }
            }
            if let message = analyticsClient.deletionMessage {
                Text(message)
                    .font(.caption).foregroundStyle(ink2)
                    .padding(.horizontal, 16).padding(.bottom, 9)
                    .accessibilityLabel("Leaderboard deletion: \(message)")
            }
            settingsToggle("Automatic updates", isOn: autoUpdateBinding)
            settingsHint("Automatic updates run from 6 PM to midnight Pacific. Restarts wait until recording and processing finish.")
            settingsRow("You're on v\(updater.appVersion)") {
                HStack(spacing: 14) {
                    // Reaching the release notes shouldn't require running
                    // an update check first — on a current build Sparkle
                    // buries them behind the "You're up to date" alert.
                    // Anchored at the running version, so the page opens on
                    // "what am I actually on" rather than the newest entry.
                    Button("Version history") {
                        usageCounters.record(.versionHistoryOpened)
                        NSWorkspace.shared.open(ReleaseNotes.url(forVersion: updater.appVersion))
                    }
                    .buttonStyle(.plain).foregroundStyle(ink2)
                    Button(updater.progress == nil ? "Check for updates now" : "Show update details") {
                        if updater.progress == nil { usageCounters.record(.updateChecked) }
                        updater.checkForUpdates()
                    }
                    .buttonStyle(.plain).foregroundStyle(linkInk)
                    .disabled(updater.progress == nil && !updater.canCheckForUpdates)
                }
                .font(.system(size: 12))
            }
        }
    }

    // Keep the action visible for every missing grant, including after revocation.
    @ViewBuilder private var permissionsCard: some View {
        if Permission.allCases.allSatisfy({ (permissionStatus[$0] ?? $0.status) == .granted }) {
            DisclosureGroup {
                permissionRows
            } label: {
                Label("All permissions granted", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(dark ? DT.moss : DT.mossLight)
            }
            .padding(14)
            .background(cardBackground)
        } else {
            settingsCard("PERMISSIONS") { permissionRows }
        }
    }

    private var permissionRows: some View {
        ForEach(Permission.allCases, id: \.self) { permission in
            settingsRow("\(permission.title) — \(permission.why)") {
                switch permissionStatus[permission] ?? permission.status {
                case .granted:
                    HStack(spacing: 6) {
                        Circle().fill(dark ? DT.moss : DT.mossLight).frame(width: 6, height: 6)
                        Text("Granted").foregroundStyle(ink2)
                    }
                    .font(.system(size: 12))
                case .undetermined:
                    Button("Grant…") { permission.request() }
                        .buttonStyle(.plain).foregroundStyle(linkInk)
                        .font(.system(size: 12))
                case .denied:
                    Button("Open System Settings") { NSWorkspace.shared.open(permission.settingsURL) }
                        .buttonStyle(.plain).foregroundStyle(linkInk)
                        .font(.system(size: 12))
                }
            }
        }
    }

    // MARK: AI cleanup card (toggle → provider → key → optional model)

    @ViewBuilder private var cleanupCard: some View {
        settingsCard("AI CLEANUP") {
            settingsRow("Rewrite provider") {
                Picker("Provider", selection: backendBinding) {
                    ForEach(Self.cleanupProviders, id: \.self) { Text(providerLabel($0)).tag($0) }
                }.labelsHidden().frame(width: 220)
            }
            if controller.settings.backend != .none {
                settingsRow("Default rewrite mode") {
                    Picker("Mode", selection: bind(\.rewriteMode, event: .settingsRewriteModeChanged)) {
                        ForEach(RewriteMode.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.labelsHidden().frame(width: 180)
                }
                DisclosureGroup("Per-app mode overrides") {
                    ForEach([("Discord", "com.hnc.Discord"), ("Slack", "com.tinyspeck.slackmacgap"),
                             ("Notes", "com.apple.Notes"), ("Safari", "com.apple.Safari"),
                             ("Chrome", "com.google.Chrome"), ("Brave", "com.brave.Browser"),
                             ("Claude", "com.anthropic.claudefordesktop"), ("ChatGPT / Codex", "com.openai.codex")], id: \.1) { app in
                        settingsRow(app.0) {
                            Picker(app.0, selection: Binding(get: { controller.settings.appRewriteModes[app.1] ?? .automatic },
                                set: { controller.setRewriteMode($0, for: app.1) })) {
                                ForEach(RewriteMode.allCases, id: \.self) { Text($0.label).tag($0) }
                            }.labelsHidden().frame(width: 180)
                        }
                    }
                    Text("Browsers default to Human. Choose AI Prompt from the app menu. No website or page content is inspected.")
                        .font(.caption).foregroundStyle(ink2)
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
            }
            if configuredRewriteBackend == .onDevice && !NativeRewrite.available {
                settingsHint("Apple on-device rewrite is unavailable on this Mac.")
            }
            if configuredRewriteBackend.needsAPIKey {
                settingsHint("Cloud cleanup sends your text and personalization details to this provider.")
                settingsRow("API key") {
                    HStack(spacing: 8) {
                        SecureField("Paste your key", text: $apiKeyDraft)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 230)
                            .disabled(controller.isRecording || controller.isWorking)
                            .focused($apiKeyFocused)
                            .onChange(of: apiKeyDraft) { _, new in
                                guard new != loadedAPIKey else { return }
                                controller.beginCloudKeyEdit(for: configuredRewriteBackend)
                            }
                            .onChange(of: apiKeyFocused) { _, focused in
                                if !focused && apiKeyDraft != loadedAPIKey { submitCloudKey() }
                            }
                            .onSubmit { submitCloudKey() }
                        Button("Check & enable") { submitCloudKey() }.fixedSize()
                            .disabled(controller.cloudChecking || controller.isRecording || controller.isWorking ||
                                      apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                settingsRow("Model (optional)") {
                    HStack(spacing: 8) {
                        TextField(CleanupFactory.defaultModel(for: configuredRewriteBackend),
                                  text: cloudModelBinding)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 230)
                            .disabled(controller.isRecording || controller.isWorking)
                            .onSubmit { submitCloudModel() }
                        if controller.settings.backend == configuredRewriteBackend {
                            Button("Check model") { submitCloudModel() }.fixedSize()
                                .disabled(controller.cloudChecking || controller.isRecording || controller.isWorking ||
                                          cloudModelDraft == controller.settings.cleanupModelOverride)
                        }
                    }
                }
                if controller.isRecording || controller.isWorking {
                    settingsHint("Finish this dictation before checking a new key or model.")
                }
                if controller.settings.pausedCloudBackend != nil {
                    settingsHint("AI cleanup is off until this key and model check succeeds. Raw dictation still works.")
                    if let code = controller.settings.pausedCloudReason,
                       let reason = RewriteFailure(rawValue: code) {
                        let issue = RewriteRecoveryIssue(backend: configuredRewriteBackend, reason: reason, paused: true)
                        settingsHint("\(issue.title). \(issue.guidance)")
                    }
                }
                if let status = controller.cloudStatusMessage {
                    settingsHint(status)
                }
                settingsHint("Leaving the key field, pressing Return or clicking Check may consume API credits. Tests send no dictation. Model changes apply after a successful check.")
                if !loadedAPIKey.isEmpty {
                    settingsHint("To remove the saved key, clear this field and press Return or leave it.")
                }
            } else if configuredRewriteBackend == .ollama {
                settingsRow("Endpoint") {
                    Text("localhost:11434 · fully local").foregroundStyle(ink2)
                }
            } else if configuredRewriteBackend == .none {
                settingsHint("With cleanup off, you get the raw transcript. No text goes to a rewrite provider.")
            }
        }
    }

    private var configuredRewriteBackend: Backend {
        controller.settings.pausedCloudBackend ?? controller.settings.backend
    }
    private func submitCloudKey() {
        let backend = configuredRewriteBackend
        guard backend.needsAPIKey, !controller.cloudChecking,
              !controller.isRecording && !controller.isWorking else { return }
        loadedAPIKey = apiKeyDraft
        let pendingModel = controller.settings.backend == .none && cloudModelDraft != controller.settings.cleanupModelOverride
            ? cloudModelDraft : nil
        controller.provideCloudKey(apiKeyDraft, for: backend, modelOverride: pendingModel)
    }
    private func submitCloudModel() {
        let backend = configuredRewriteBackend
        guard backend.needsAPIKey, !controller.cloudChecking,
              !controller.isRecording && !controller.isWorking,
              cloudModelDraft != controller.settings.cleanupModelOverride else { return }
        if controller.settings.backend == backend { controller.provideCloudModel(cloudModelDraft, for: backend) }
        else { submitCloudKey() }
    }

    private func providerLabel(_ b: Backend) -> String {
        switch b {
        case .anthropic: return "Anthropic (Claude)"
        case .openai: return "OpenAI"
        case .groq: return "Groq"
        case .openrouter: return "OpenRouter"
        case .onDevice: return "On-device (Apple, experimental)"
        case .ollama: return "Ollama (local)"
        case .none: return "Off"
        }
    }

    // Always include the current value so the Picker selection is never orphaned.
    private var whisperModelOptions: [(String, String)] {
        var opts = Self.whisperModels
        let current = controller.settings.whisperModel
        if !opts.contains(where: { $0.0 == current }) { opts.insert((current, current), at: 0) }
        return opts
    }

    // The catalog never includes the picker's placeholder for an unsupported saved choice.
    static func supportedLanguages(for modelID: String) -> [(String, String)] {
        if modelID == WhistleEngine.modelID {
            return Self.languages.filter { WhistleEngine.supports(language: $0.0) }
        }
        if let codes = LocalModel(rawValue: modelID)?.codes {
            return codes.map { ($0, LocalModel.displayName($0)) }.sorted { $0.1 < $1.1 }
        }
        if modelID.hasSuffix(".en") { return Self.languages.filter { $0.0 == "en" } }
        return Self.languages
    }

    static func languageOptions(_ supported: [(String, String)], including current: String) -> [(String, String)] {
        guard !supported.contains(where: { $0.0 == current }) else { return supported }
        let label = Self.languages.first(where: { $0.0 == current })?.1 ?? LocalModel.displayName(current)
        return [(current, "\(label) (unsupported)")] + supported
    }

    private func reloadAPIKeyDraft() {
        let backend = configuredRewriteBackend
        loadedAPIKey = backend.needsAPIKey ? (Keychain.key(for: backend) ?? "") : ""
        apiKeyDraft = loadedAPIKey
    }

    // MARK: bindings

    /// Generic setting binding that persists on write.
    private func bind<V>(_ keyPath: WritableKeyPath<Settings, V>, event: UsageCounters.Event? = nil) -> Binding<V> {
        Binding(
            get: { controller.settings[keyPath: keyPath] },
            set: {
                controller.settings[keyPath: keyPath] = $0; controller.settings.save()
                if let event { usageCounters.record(event) }
            }
        )
    }

    private var clipboardCopyBinding: Binding<Bool> {
        Binding(get: { controller.settings.copyToClipboard }, set: { enabled in
            controller.settings.selectClipboardCopy(enabled)
            controller.settings.save()
            usageCounters.record(.settingsClipboardChanged)
        })
    }

    /// Hotkey needs the tap restarted, so it goes through the controller.
    private var hotkeyBinding: Binding<Hotkey> {
        Binding(get: { controller.settings.hotkey }, set: { controller.updateHotkey($0) })
    }

    /// Dock visibility applies immediately by flipping the activation policy —
    /// persisting alone would leave the Dock unchanged until the next launch.
    private var showInDockBinding: Binding<Bool> {
        Binding(
            get: { controller.settings.showInDock },
            set: { show in
                controller.settings.showInDock = show
                controller.settings.save()
                usageCounters.record(.settingsDockChanged)
                NSApp.setActivationPolicy(show ? .regular : .accessory)
                if show { NSApp.activate(ignoringOtherApps: true) }
            }
        )
    }

    /// Applies immediately via SMAppService, not just at next launch — a
    /// toggle that does nothing until a relaunch reads as broken.
    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { controller.settings.launchAtLogin },
            set: { enabled in
                controller.settings.launchAtLogin = enabled
                controller.settings.save()
                usageCounters.record(.settingsLoginChanged)
                LoginItem.apply(enabled)
            }
        )
    }

    /// Await the swap and preparation so failures and progress reach the UI.
    private var whisperModelBinding: Binding<String> {
        Binding(get: { controller.settings.whisperModel },
                set: { newValue in
                    if let option = LocalModel(rawValue: newValue), option.needsPreparation {
                        guide = option
                    } else { modelPreparation.choose(newValue, controller: controller) }
                })
    }

    private var cloudModelBinding: Binding<String> {
        Binding(get: { cloudModelDraft }, set: { cloudModelDraft = $0 })
    }
    private var backendBinding: Binding<Backend> {
        Binding(
            get: { configuredRewriteBackend },
            set: { b in
                controller.chooseBackend(b)
                usageCounters.record(.cleanupBackendChanged)
                reloadAPIKeyDraft()
                cloudModelDraft = controller.settings.cleanupModelOverride
            }
        )
    }

    /// Turning sharing on sends the first sync immediately rather than
    /// waiting for the next dictation, so the leaderboard has something to
    /// show right away.
    private var shareAnalyticsBinding: Binding<Bool> {
        Binding(
            get: { controller.settings.shareAnalytics },
            set: { on in
                controller.settings.shareAnalytics = on
                if !on { controller.productUsage.reset() }
                let saved = controller.settings.save()
                if !saved {
                    // A failed ON must never initiate a sync; a failed OFF stays
                    // disabled in memory and must not masquerade as durable.
                    controller.settings.shareAnalytics = false
                    analyticsPersistenceError = true
                }
                if on && saved { analyticsClient.syncIfDue(controller: controller, force: true) }
            }
        )
    }

    private func refreshLeaderboard() async {
        isRefreshingLeaderboard = true
        defer { isRefreshingLeaderboard = false }
        _ = await analyticsClient.syncNow(controller: controller)
        guard !Task.isCancelled, controller.settings.shareAnalytics else { return }
        await analyticsClient.fetchLeaderboard(deviceId: analyticsIdentity.identity.deviceId)
        // Only a fresh, visible result qualifies. A cached row, a failed load
        // or a visit before the first rank must leave the welcome available.
        guard !Task.isCancelled, pane == .leaderboard, controller.settings.shareAnalytics,
              !hasWelcomedLeaderboardRank, analyticsClient.leaderboardError == nil,
              analyticsClient.syncError == nil, let you = analyticsClient.leaderboard?.you,
              you.rank > 0 else { return }
        showRankWelcome = true
    }

    private func commitLeaderboardName() {
        guard let normalized = LeaderboardDisplayName.normalize(leaderboardNameDraft) else {
            leaderboardNameValidationError = "Enter a nickname to join the leaderboard."
            return
        }
        leaderboardNameValidationError = nil
        leaderboardNameDraft = normalized

        let changed = normalized != analyticsIdentity.identity.displayName
        guard changed || analyticsClient.syncError != nil else { return }
        if changed { usageCounters.record(.leaderboardNameChanged) }
        analyticsIdentity.identity.displayName = normalized
        syncAndRefreshLeaderboard()
    }

    private func syncAndRefreshLeaderboard() {
        Task {
            if await analyticsClient.syncNow(controller: controller) {
                await analyticsClient.fetchLeaderboard(deviceId: analyticsIdentity.identity.deviceId)
            }
        }
    }

    private var autoUpdateBinding: Binding<Bool> {
        Binding(
            get: { controller.settings.automaticUpdates },
            set: {
                controller.settings.automaticUpdates = $0
                controller.settings.save()
                UpdaterController.shared.setAutomaticChecks($0)
                usageCounters.record(.settingsUpdatesChanged)
            }
        )
    }

    private func settingsHint(_ text: String, warning: Bool = false) -> some View {
        Text(text)
            .font(.callout).foregroundStyle(warning ? (dark ? DT.warnAmber : DT.destructive) : ink2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.bottom, 10)
    }

    private func settingsDisclosure(_ title: String, @ViewBuilder content: @escaping () -> some View) -> some View {
        DisclosureGroup(title) {
            VStack(alignment: .leading, spacing: 8) { content() }
                .font(.callout).foregroundStyle(ink2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func settingsCard(_ header: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(header)
                .font(.system(size: 11, weight: .bold)).kerning(0.5).foregroundStyle(ink2)
                .padding(.horizontal, 16).padding(.vertical, 10)
            Divider().overlay(hair)
            rows()
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(card))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(hair))
    }

    private func settingsRow(_ label: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack {
            Text(label).font(.system(size: 13)).foregroundStyle(ink)
            Spacer()
            trailing().font(.system(size: 13))
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

    private func settingsToggle(_ label: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(label).font(.system(size: 13)).foregroundStyle(ink)
            Spacer()
            Toggle(label, isOn: isOn).toggleStyle(.switch).tint(DT.moss).labelsHidden()
                .accessibilityLabel(label)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    // MARK: shared empty state (dashed border, waveform, CTA)

    private func emptyPanel(title: String, body bodyText: String, button: String?,
                             action: (() -> Void)? = nil) -> some View {
        VStack(spacing: 12) {
            EmptyWave()
                .frame(width: 220, height: 34)
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(ink)
            Text(bodyText)
                .font(.system(size: 12.5)).foregroundStyle(ink2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            if let button {
                Button(button) { action?() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(DT.emberLight))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56).padding(.horizontal, 20)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(hair, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        )
    }
}

private struct SidebarRow: View {
    let title: String
    let symbol: String
    let tint: Color
    var selected = false
    var tip: String?
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let ink = dark ? DT.inkDark : DT.inkLight
        let selection = dark ? DT.emberDark.opacity(0.15) : DT.emberLight.opacity(0.11)
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 20)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(ink)
                Spacer(minLength: 0)
                if let tip {
                    Image(systemName: "lightbulb")
                        .foregroundStyle(dark ? DT.ink2Dark : DT.ink2Light)
                        .help(tip)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(selected ? selection : ink.opacity(hovering ? 0.06 : 0),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(tip ?? "")
    }
}

/// The animated brand ring — r = 0.34·size, 0.62 rad gap, ±10% five-lobe
/// wobble drifting at 0.7 rad/s (design phases 03/05/06).
struct RingGlyph: View {
    var size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                ringCanvas(t: 0)
            } else {
                TimelineView(.animation) { context in
                    ringCanvas(t: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .frame(width: size, height: size)
    }

    private func ringCanvas(t: Double) -> some View {
        Canvas { ctx, canvasSize in
            let w = canvasSize.width, h = canvasSize.height
            let cx = w / 2, cy = h / 2
            let R = min(w, h) * 0.34, gap = 0.62, off = -1.0
            var path = Path()
            var a = off + gap / 2
            var first = true
            while a <= off + 2 * .pi - gap / 2 {
                let r = R * (1 + 0.10 * sin(a * 5 - t * 0.7))
                let p = CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r)
                if first { path.move(to: p); first = false } else { path.addLine(to: p) }
                a += 0.045
            }
            ctx.stroke(path, with: .color(DT.emberWave),
                       style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }
}

/// Empty-state waveform: y = mid + sin(0.045x − 1.7t)·1.3·win(u).
private struct EmptyWave: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                waveCanvas(t: 0)
            } else {
                TimelineView(.animation) { context in
                    waveCanvas(t: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
    }

    private func waveCanvas(t: Double) -> some View {
        Canvas { ctx, size in
            let w = size.width, mid = size.height / 2
            var path = Path()
            var x: Double = 0
            var first = true
            while x <= w {
                let y = mid + sin(0.045 * x - 1.7 * t) * 1.3 * Voiceline.window(x / w) * 8
                if first { path.move(to: CGPoint(x: x, y: y)); first = false }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
                x += 2
            }
            let color = scheme == .dark ? DT.dimWaveDark : DT.dimWaveLight
            ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }
}

private enum BoardLayout {
    static let inset: CGFloat = 12
    // A minimum so even a longer rank can expand without wrapping.
    static let rankColumn: CGFloat = 48
}

/// The part of the leaderboard that stays anonymous.
///
/// Each row is three redaction bars — no rank, no name, no total — under a
/// highlight that sweeps across them, staggered so the tail cascades rather
/// than pulsing in unison. The bars deliberately do not resolve into content:
/// a skeleton promises data that is coming, and this one is withholding it.
///
/// Rows also dim as they descend, so the board dissolves at the bottom instead
/// of stopping on a countable last row. That fade is the whole point — the
/// tail says "this continues", not "there are exactly this many more".
///
/// One timeline drives every bar. Seven rows of three independently animating
/// `Canvas` views is a lot of redraw for a pane that is otherwise static text.
private struct MaskedBoardTail: View {
    var count: Int
    /// A revealed row sits above us, so the first masked row needs a rule.
    var leadingDivider: Bool
    var hair: Color
    var tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Uneven, and prime-ish against `count`, so the column reads as hidden
    /// names of different lengths instead of a repeating pattern.
    private static let nameWidths: [CGFloat] = [104, 78, 122, 88, 68, 112, 94]

    private static let barHeight: CGFloat = 9

    @ViewBuilder var body: some View {
        if count > 0 {
            if reduceMotion {
                rows(t: 0)
            } else {
                // 30 fps, not `.animation`: the sweep is slow and the tail is
                // twenty-odd canvases, so display-rate redraw buys nothing.
                TimelineView(.periodic(from: .now, by: 1.0 / 30)) { context in
                    rows(t: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
    }

    private func rows(t: Double) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(0..<count), id: \.self) { i in
                if i > 0 || leadingDivider {
                    Rectangle().fill(hair).frame(height: 1).opacity(fade(i))
                }
                row(index: i, t: t)
            }
        }
        .padding(.horizontal, BoardLayout.inset)
        // One announcement for the whole tail. Seven identical "anonymous
        // entry" rows would be noise, and the count is not the point.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Anonymous entries. Names below the top are hidden.")
    }

    /// Scaled to `count` so the ramp lands in the same place whether two rows
    /// are masked or seven. It stops short of zero on purpose: a row that
    /// vanished outright would put a hard edge back at a countable position.
    private func fade(_ index: Int) -> Double {
        1 - 0.74 * (Double(index) / Double(max(1, count - 1)))
    }

    private func row(index: Int, t: Double) -> some View {
        let stagger = Double(index) * 0.42
        return HStack(spacing: 12) {
            bar(width: 18, t: t - stagger)
                .frame(width: BoardLayout.rankColumn, alignment: .leading)
            bar(width: Self.nameWidths[index % Self.nameWidths.count], t: t - stagger - 0.18)
            Spacer(minLength: 12)
            bar(width: 52, t: t - stagger - 0.34)
        }
        .padding(.vertical, 11)
        .opacity(fade(index))
    }

    /// A redaction bar lit by a highlight travelling left→right at 90 pt/s.
    private func bar(width: CGFloat, t: Double) -> some View {
        Canvas { ctx, size in
            let shape = Path(roundedRect: CGRect(origin: .zero, size: size),
                             cornerRadius: size.height / 2)
            ctx.fill(shape, with: .color(tint))
            let span = size.width + 150
            let head = (t * 90).truncatingRemainder(dividingBy: span) - 75
            let gradient = Gradient(stops: [
                .init(color: tint.opacity(0), location: 0),
                .init(color: tint.opacity(0.85), location: 0.5),
                .init(color: tint.opacity(0), location: 1),
            ])
            ctx.fill(shape, with: .linearGradient(gradient,
                                                  startPoint: CGPoint(x: head - 38, y: 0),
                                                  endPoint: CGPoint(x: head + 38, y: 0)))
        }
        .frame(width: width, height: Self.barHeight)
    }
}

/// A single-field "type + Enter (or Add)" row used by the Dictionary pane.
private struct InlineAddField: View {
    let placeholder: String
    let fill: Color
    let ink: Color
    let accent: Color
    let onAdd: (String) -> Void
    @State private var text = ""

    var body: some View {
        HStack(spacing: 8) {
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 8).fill(fill))
                .onSubmit(commit)
            Button("Add") { commit() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(accent))
        }
    }

    private func commit() {
        let value = text.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }
        onAdd(value)
        text = ""
    }
}

/// A trigger + expansion add row used by the Snippets pane.
private struct SnippetAddRow: View {
    let fill: Color
    let ink: Color
    let ink2: Color
    let accent: Color
    let onAdd: (String, String) -> Void
    @State private var trigger = ""
    @State private var expansion = ""

    var body: some View {
        HStack(spacing: 8) {
            TextField("trigger", text: $trigger)
                .textFieldStyle(.plain).font(.system(size: 13)).frame(width: 140)
                .padding(9).background(RoundedRectangle(cornerRadius: 8).fill(fill))
            TextField("expands to…", text: $expansion)
                .textFieldStyle(.plain).font(.system(size: 13))
                .padding(9).background(RoundedRectangle(cornerRadius: 8).fill(fill))
                .onSubmit(commit)
            Button("Add") { commit() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(accent))
        }
    }

    private func commit() {
        let t = trigger.trimmingCharacters(in: .whitespaces)
        let e = expansion.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !e.isEmpty else { return }
        onAdd(t, e)
        trigger = ""; expansion = ""
    }
}

/// One take in the History pane.
///
/// A row of its own, rather than a closure inside `historyPane`, for two
/// reasons: `LazyVStack` can leave it unbuilt until it scrolls into view, and a
/// copy acknowledgement redraws the row that was copied instead of every row in
/// the log.
private struct HistoryRow: View {
    let entry: HistoryEntry
    let favorite: () -> Void
    let edit: () -> Void
    let delete: () -> Void
    let isCopied: Bool
    let copyFailed: Bool
    let onCopy: () -> Void
    @Environment(\.colorScheme) private var scheme

    /// One line is all that is ever drawn, but `Text` measures whatever string
    /// it is handed — and a take can be a whole dictated paragraph. Hand it a
    /// bounded prefix (still far longer than any row is wide, so SwiftUI's own
    /// tail truncation is what the user sees) and the copy button keeps working
    /// from `entry.text`, which stays whole.
    private static let previewLimit = 512

    private var dark: Bool { scheme == .dark }
    private var ink: Color { dark ? DT.inkDark : DT.inkLight }
    private var ink2: Color { dark ? DT.ink2Dark : DT.ink2Light }
    private var hair: Color { dark ? .white.opacity(0.09) : .black.opacity(0.08) }
    private var fill: Color { dark ? .white.opacity(0.06) : .black.opacity(0.05) }

    private var preview: String { String(entry.text.prefix(Self.previewLimit)) }

    var body: some View {
        HStack(spacing: 12) {
            Text(entry.timestamp, format: .dateTime.hour().minute())
                .font(.system(size: 11)).foregroundStyle(ink2).frame(width: 56, alignment: .leading)
            AppIdentityLabel(name: entry.app, iconSize: 16, spacing: 5)
                .font(.system(size: 10, weight: .bold)).foregroundStyle(ink2)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5).fill(fill))
            Text(preview)
                .font(.system(size: 12.5)).foregroundStyle(ink)
                .lineLimit(1).truncationMode(.tail)
            Spacer()
            if entry.pasteIssue != nil {
                Label("Check paste", systemImage: "exclamationmark.circle")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ink)
                    .fixedSize()
                    .help("Automatic insertion wasn’t confirmed. Check the editor first. If the text is missing, use Copy and paste it manually.")
                    .accessibilityHint("Check the editor before pasting manually.")
            } else if entry.awaitingDelivery == true && !isCopied {
                Label("Ready to copy", systemImage: "doc.badge.clock")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ink)
                    .fixedSize()
                    .help("Check the editor first. If the text is missing, choose Copy.")
            } else {
                Text("\(entry.words)").font(.system(size: 11)).foregroundStyle(ink2)
            }
            Button(action:favorite) {
                Image(systemName:entry.favorite == true ? "star.fill" : "star")
            }.buttonStyle(.plain).foregroundStyle(DT.moss)
                .accessibilityLabel(entry.favorite == true ? "Remove from favorites" : "Add to favorites")
            Menu {
                Button("Edit…",action:edit)
                Button("Delete…",role:.destructive,action:delete)
            } label: { Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton)
                .fixedSize().accessibilityLabel("Dictation actions")
            Button(action: onCopy) {
                if copyFailed {
                    Label("Copy failed", systemImage: "exclamationmark.circle")
                        .help("Try again or choose Edit to select the full text.")
                } else {
                    Label(isCopied ? "Copied" : "Copy", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                }
            }
            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(dark ? DT.emberDark : DT.emberLight)
            .animation(.easeOut(duration: 0.15), value: isCopied)
        }
        .padding(.vertical, 10)
        .overlay(Rectangle().fill(hair).frame(height: 1), alignment: .top)
    }
}
