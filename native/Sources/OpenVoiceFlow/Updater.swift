import AppKit
import Combine
import Foundation
import Sparkle

/// Where the app sends people for release notes.
///
/// The same page backs Sparkle's "Version History" button — the appcast's
/// `sparkle:fullReleaseNotesLink` points here, and Sparkle offers that button
/// on the "You're up to date!" alert. Kept in one place so the in-app link and
/// the feed can't drift onto different pages. The page itself is generated
/// from CHANGELOG.md by scripts/build_releases.py.
enum ReleaseNotes {
    static let historyURL = URL(string: "https://openvoiceflow.com/releases.html")!

    /// The notes for one specific version, as an anchored card on that page.
    static func url(forVersion version: String) -> URL {
        URL(string: "https://openvoiceflow.com/releases.html#v\(version)") ?? historyURL
    }
}

/// Keep Sparkle's update offer, download progress and error UI. Once the user
/// accepts the update, continue installing without a second confirmation.
@MainActor
private final class UpdateUserDriver: SPUStandardUserDriver {
    override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        reply(.install)
    }
}

/// Receives Sparkle's appcast results.
///
/// Sparkle wants its delegate at construction time, before `UpdaterController`
/// finishes initializing, so this is a small forwarding object rather than the
/// controller itself. The protocol is main-actor annotated, hence `@MainActor`.
@MainActor
private final class UpdaterProbe: NSObject, SPUUpdaterDelegate {
    var onFound: ((SUAppcastItem) -> Void)?
    var onCheckAllowed: (() -> Void)?
    var onAppcastLoaded: (() -> Void)?
    var onNotFound: ((Bool) -> Void)?
    var onAborted: ((Bool, Bool) -> Void)?
    var onFinished: ((Bool) -> Void)?
    var onReadyToInstall: ((@escaping () -> Void) -> Void)?
    var onPostponeRelaunch: ((@escaping () -> Void) -> Bool)?
    var onWillRelaunch: ((String) -> Void)?
    private var installingBuild: String?

    // Sparkle 2.9.4 SUErrors.h: the ObjC enum cases are not exported as
    // top-level Swift symbols. Keep these pinned to the framework version.
    private let noUpdateCode = 1001
    private let userCanceledInstallationCode = 4007
    private static let deferredCheckDomain = "app.openvoiceflow.update-schedule"

    /// Sparkle can start a check on its own (including after waking or
    /// resuming an installer). Apply the same window to that path.
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard updateCheck == .updates ||
                (updater.automaticallyChecksForUpdates && UpdateSchedule.allowsAutomaticUpdate(at: Date())) else {
            throw NSError(domain: Self.deferredCheckDomain, code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Automatic updates resume after 6 PM Pacific."
            ])
        }
        onCheckAllowed?()
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        onFound?(item)
    }

    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        onAppcastLoaded?()
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        let reason = (error as NSError).userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber
        onNotFound?((reason?.intValue ?? -1) == SPUNoUpdateFoundReason.onLatestVersion.rawValue)
    }

    /// Every ended check lands here, including the ones that ended badly — an
    /// appcast that wouldn't load or parse reports neither found nor
    /// not-found, so this is the only signal that the check told us nothing.
    /// "No update found" aborts through here too; the controller tells the
    /// cases apart by whether a result already arrived.
    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        guard (error as NSError).domain != Self.deferredCheckDomain else { return }
        let code = (error as NSError).code
        onAborted?(code == noUpdateCode, code == userCanceledInstallationCode)
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        guard (error as NSError?)?.domain != Self.deferredCheckDomain else { return }
        let code = (error as NSError?)?.code
        onFinished?(error != nil && code != noUpdateCode && code != userCanceledInstallationCode)
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        onPostponeRelaunch?(installHandler) ?? false
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        installingBuild = item.versionString
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        if let installingBuild { onWillRelaunch?(installingBuild) }
        installingBuild = nil
    }

    /// Sparkle has downloaded and verified an update and would, by default,
    /// install it when the app quits. A menu-bar app never quits, so left
    /// alone the update sat on disk until Sparkle's week-long "impatient"
    /// interval finally raised a dialog — the "it only updates when I check by
    /// hand" report. Returning true takes ownership: the controller invokes
    /// the handler as soon as the app is idle, which installs and relaunches.
    func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        onReadyToInstall?(immediateInstallHandler)
        return true
    }
}

/// In-app updates via Sparkle 2 with an EdDSA-signed appcast.
///
/// `SUFeedURL` (the appcast) and `SUPublicEDKey` (the signature-verification
/// key) live in Info.plist; the matching private key signs each build in the
/// release pipeline. Automatic checks and restarts use the evening Pacific
/// window (`UpdateSchedule`) and catch up on evening launch or wake. Sparkle's
/// interval-based scheduler is subject to the same window. The menu-bar
/// "Check for Updates…" item drives a manual check at any time.
///
/// Ships in the *notarized DMG* path only — a menu-bar app with a global event
/// tap can't be sandboxed, so it updates itself via Sparkle rather than the App
/// Store (native/README.md). Until an appcast is hosted and `SUPublicEDKey` is
/// set, checks simply find nothing — Sparkle refuses unsigned updates by design.
@MainActor
final class UpdaterController: ObservableObject {
    static let shared = UpdaterController()

    private let updater: SPUUpdater
    private let userDriver: UpdateUserDriver
    private let probe: UpdaterProbe
    private var canCheckObservation: NSKeyValueObservation?

    /// Mirrors Sparkle's `canCheckForUpdates` so SwiftUI re-renders the
    /// "Check for updates now" CTA when a launch/scheduled check finishes —
    /// otherwise the button, in a persistent window, could stay disabled until
    /// the view happened to reload.
    @Published private(set) var canCheckForUpdates = false

    private static let lastSuccessfulCheckKey = DashboardLaunch.successfulCheckKey
    @Published private(set) var status = UpdateCheckStatus(
        lastSuccessfulCheckAt: UserDefaults.standard.object(forKey: lastSuccessfulCheckKey) as? Date
    )
    private var loadedFreshAppcast = false
    var updateAvailable: Bool {
        if case .available = status.result { return true }
        return false
    }
    var availableVersion: String? {
        if case .available(let version) = status.result { return version }
        return nil
    }
    var hasCheckedForUpdates: Bool { status.result == .current }

    let relaunch = UpdateRelaunch()
    private let progressPanel = UpdateProgressPanel()
    @Published private(set) var progress: UpdateProgress?
    func isBusy() -> Bool { relaunch.activeWork() != nil }

    func showUpdateProgress() {
        if let progress { progressPanel.show(progress) }
    }

    /// Fires at the next 6 PM Pacific deadline (UpdateSchedule).
    private var scheduledCheck: Timer?
    private var wakeObserver: NSObjectProtocol?
    private static let lastScheduledCheckKey = DashboardLaunch.scheduledCheckKey

    private init() {
        let probe = UpdaterProbe()
        self.probe = probe
        // Use Sparkle's updater directly to supply the standard UI with our
        // one change to the ready-to-install step.
        let userDriver = UpdateUserDriver(hostBundle: .main, delegate: nil)
        self.userDriver = userDriver
        updater = SPUUpdater(
            hostBundle: .main,
            applicationBundle: .main,
            userDriver: userDriver,
            delegate: probe
        )
        probe.onCheckAllowed = { [weak self] in
            self?.loadedFreshAppcast = false
            self?.status.begin()
        }
        probe.onAppcastLoaded = { [weak self] in self?.loadedFreshAppcast = true }
        probe.onFound = { [weak self] item in
            guard let self else { return }
            // Sparkle can resume a cached download and emit didFindValidUpdate
            // without an appcast request. Do not misdate that as a fresh check.
            self.status.found(version: item.displayVersionString,
                              verifiedAt: self.loadedFreshAppcast ? Date() : nil)
            if self.loadedFreshAppcast { self.saveSuccessfulCheck() }
        }
        probe.onNotFound = { [weak self] isCurrent in
            guard let self else { return }
            self.status.notFound(isCurrent: isCurrent, at: Date())
            self.saveSuccessfulCheck()
        }
        probe.onAborted = { [weak self] expectedNoUpdate, userCanceled in
            if self?.relaunch.automatic == true { DashboardLaunch.clearBackgroundInstall() }
            self?.relaunch.reset()
            self?.status.aborted(expectedNoUpdate: expectedNoUpdate, userCanceled: userCanceled)
        }
        probe.onFinished = { [weak self] errorOccurred in
            if self?.relaunch.automatic == true { DashboardLaunch.clearBackgroundInstall() }
            self?.relaunch.reset()
            self?.status.finished(errorOccurred: errorOccurred)
            self?.loadedFreshAppcast = false
        }
        relaunch.onChange = { [weak self] progress, automatic in
            guard let self else { return }
            let first = self.progress == nil
            self.progress = progress
            if first, let progress, !automatic {
                // Retire Sparkle's download/extraction window while the
                // relaunch waits for active work or restarts the app.
                self.userDriver.dismissUpdateInstallation()
                self.progressPanel.show(progress)
            } else {
                self.progressPanel.update(progress)
            }
        }
        probe.onReadyToInstall = { [weak self] install in
            self?.relaunch.stageAutomatic(install)
        }
        probe.onPostponeRelaunch = { [weak self] continueInstall in
            self?.relaunch.shouldPostpone(continueInstall) ?? false
        }
        probe.onWillRelaunch = { [weak self] build in
            // Write only for a committed unattended install, after Sparkle
            // has honored any postponement. Manual relaunches stay visible.
            if self?.relaunch.automatic == true {
                DashboardLaunch.markBackgroundInstall(build: build)
            } else {
                DashboardLaunch.clearBackgroundInstall()
            }
        }
        progressPanel.installNow = { [weak self] in self?.relaunch.installNow() }
        // Sparkle may schedule a check at launch; UpdaterProbe gates it.
        do {
            try updater.start()
        } catch {
            NSLog("Failed to start updater: %@", error.localizedDescription)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                let alert = NSAlert()
                alert.messageText = "Unable to Check for Updates"
                alert.informativeText = "Please verify you have the latest version of OpenVoiceFlow and contact the developer if the issue persists."
                alert.runModal()
            }
            return
        }
        // Honor the user's saved preference for automatic updates.
        apply(automatic: Settings.load().automaticUpdates)
        // Keep the published flag in sync with Sparkle's KVO-observable state.
        canCheckForUpdates = updater.canCheckForUpdates
        canCheckObservation = updater.observe(
            \.canCheckForUpdates, options: [.new]
        ) { [weak self] _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor in self?.canCheckForUpdates = value }
        }
        // Catch up on evening launch and arm the next deadline. Daytime
        // launches and wakes wait for the next evening.
        runScheduledCheckIfDue()
        refreshUpdateStatus()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.relaunch.resumeWhenIdle()
                self?.runScheduledCheckIfDue()
            }
        }
    }

    // MARK: Daily schedule

    /// Runs the background check when a deadline has passed unmet, and always
    /// (re)arms the timer for the next deadline. Safe to call repeatedly.
    func runScheduledCheckIfDue(now: Date = Date()) {
        var retryBusySession = false
        defer { armScheduledCheck(after: now, retryBusySession: retryBusySession) }
        guard updater.automaticallyChecksForUpdates else { return }
        let last = UserDefaults.standard.object(forKey: Self.lastScheduledCheckKey) as? Date
        guard UpdateSchedule.isCheckDue(now: now, lastCheck: last) else { return }
        // Sparkle drops a background check while a session is running. Retry
        // this unmet deadline today, without starting a second session.
        guard !updater.sessionInProgress else {
            retryBusySession = true
            return
        }
        UserDefaults.standard.set(now, forKey: Self.lastScheduledCheckKey)
        // The background driver, not the probe: with automatic downloads on
        // this is the path that fetches, verifies and stages the update, and
        // it ends in `willInstallUpdateOnQuit` above.
        updater.checkForUpdatesInBackground()
    }

    private func armScheduledCheck(after now: Date, retryBusySession: Bool) {
        scheduledCheck?.invalidate()
        // A minute past the deadline, so the timer never lands a hair early and
        // computes "not due yet". A busy Sparkle session gets a short retry.
        let fireAt = retryBusySession ? now.addingTimeInterval(15) : UpdateSchedule.nextDeadline(after: now).addingTimeInterval(60)
        let timer = Timer(fire: fireAt, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.runScheduledCheckIfDue() }
        }
        timer.tolerance = retryBusySession ? 5 : 300
        RunLoop.main.add(timer, forMode: .common)
        scheduledCheck = timer
    }

    // MARK: Manual updates

    /// The running app's marketing version (e.g. "0.4.2"), read from the bundle
    /// so the UI never hardcodes it.
    var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    /// Silent appcast probe: no Sparkle UI, just the delegate callbacks that
    /// tell the sidebar whether this build is the latest one.
    ///
    /// Skipped when the user has turned automatic updates off — that switch is
    /// an opt-out of background network checks, not just of silent installs —
    /// and while a check is already running, where Sparkle would ignore it.
    func refreshUpdateStatus() {
        guard updater.automaticallyChecksForUpdates,
              UpdateSchedule.allowsAutomaticUpdate(at: Date()),
              !updater.sessionInProgress else { return }
        updater.checkForUpdateInformation()
    }

    /// Manual "Check for Updates…" / "Check for updates now" — shows Sparkle's
    /// standard UI so an on-demand check always has clear feedback.
    func checkForUpdates() {
        if progress != nil { showUpdateProgress(); return }
        guard canCheckForUpdates else { return }
        // Sparkle focuses an existing update dialog instead of launching a
        // second session. Do not discard a result already received by it.
        updater.checkForUpdates()
    }

    /// The sidebar's "Update" action. Sparkle owns the download, signature and
    /// notarization checks, and the relaunch, so this hands the user straight
    /// to that flow for the version the probe already found.
    func installAvailableUpdate() {
        guard updateAvailable else { return }
        checkForUpdates()
    }

    /// Toggle automatic updates (Settings ▸ Automatic updates): both the daily
    /// scheduled check and the silent background download+install.
    func setAutomaticChecks(_ enabled: Bool) {
        apply(automatic: enabled)
        if enabled {
            runScheduledCheckIfDue()
            refreshUpdateStatus()
        } else {
            // A staged update whose immediate-install handler we already
            // accepted must finish: Sparkle stalls its cycle until called.
            // Turning off automatic checks prevents future checks/downloads,
            // not the already-accepted installation (also installed on quit).
            // The status was learned from a check the user has now opted out
            // of; stop asserting it rather than letting it go stale.
            status.invalidate()
        }
    }

    /// Drop what the last check established, so the footer falls back to the
    /// bare version instead of vouching for a build nothing verified.
    private func saveSuccessfulCheck() {
        UserDefaults.standard.set(status.lastSuccessfulCheckAt, forKey: Self.lastSuccessfulCheckKey)
    }

    /// "Automatic" means check on the schedule AND download+install in the
    /// background (installed on next relaunch). Sparkle requires downloads to be
    /// gated behind checks, so both flip together. Signature + notarization are
    /// still verified before any install.
    private func apply(automatic: Bool) {
        updater.automaticallyChecksForUpdates = automatic
        updater.automaticallyDownloadsUpdates = automatic
    }
}
