import AppKit
import ServiceManagement
import SwiftUI
import os

/// Launch-at-login via SMAppService. Register/unregister are status-guarded
/// so applying an unchanged setting at every launch stays a no-op instead of
/// an error or a duplicate registration.
@MainActor
enum LoginItem {
    static func apply(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled, service.status != .enabled {
                try service.register()
            } else if !enabled, service.status == .enabled {
                try service.unregister()
            }
        } catch {
            // Not worth an alert: the user can flip the Settings toggle again,
            // and System Settings ▸ Login Items always shows the truth.
            Logger(subsystem: "app.openvoiceflow", category: "loginitem")
                .error("apply(\(enabled)) failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Entry point. A menu-bar (`LSUIElement`) app: no Dock icon by default, a
/// `MenuBarExtra` for control (design phase 02), a dashboard window (phase
/// 03), and first-run onboarding (phase 04).
@main
struct OpenVoiceFlowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var icon = StatusIconAnimator()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(controller: delegate.controller, showOnboarding: delegate.showOnboarding,
                        showDashboard: delegate.showMainWindow)
        } label: {
            MenuBarLabel(controller: delegate.controller, icon: icon, dashboard: delegate.dashboard)
        }

        Window("OpenVoiceFlow", id: "dashboard") {
            DashboardView(controller: delegate.controller)
                .background(DashboardWindowReader(presenter: delegate.dashboard))
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 1000, height: 768)
    }
}

/// Owns the first-run window because accessory/menu-bar apps do not reliably
/// present dormant SwiftUI Window scenes at launch.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let controller = AppController()
    let dashboard = DashboardPresenter()
    private var onboardingWindow: NSWindow?
    private let onboardingParakeet = OnboardingParakeet()
    private var rewriteRecoveryWindow: NSPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // First thing, before anything else stands up: if this is a launch
        // straight off the install DMG, hand off to the copy in /Applications
        // and stop here — this process is already on its way out.
        if FirstLaunchRelocator.relocateToApplicationsIfNeeded() { return }
        if !controller.settings.settingsLoadFailed {
            controller.recordDiscovery(.appLaunched)
            if controller.settings.shareAnalytics && !controller.privateMode {
                controller.productUsage.firstOpen(isNewInstall: controller.settings.isNewInstall,
                                                  preference: controller.settings.googleAnalyticsPreference)
            }
            CrashReporter.shared.start()
            DictationDiagnostics.shared.start(defaultEnabled: CrashReporter.shared.enabled && controller.settings.shareAnalytics,
                                               privateMode: controller.privateMode)
        }
        let openDashboard = DashboardLaunch.shouldOpen(
            login: DashboardLaunch.isLogin(NSAppleEventManager.shared().currentAppleEvent),
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
        // No-op unless this launch was itself the relaunch a relocation just
        // triggered, in which case the install DMG may still be mounted —
        // sweep it away rather than leave a stray disk-image icon.
        FirstLaunchRelocator.ejectStaleInstallVolumesIfAny()
        controller.onRecoveryIssue = { [weak self] issue in self?.showRewriteRecovery(issue) }
        controller.onRecoveryResolved = { [weak self] in self?.rewriteRecoveryWindow?.orderOut(nil) }
        // LSUIElement starts as an accessory. Showing the Dock icon and
        // opening the dashboard are separate decisions.
        if controller.settings.showInDock { NSApp.setActivationPolicy(.regular) }
        // Start Sparkle at launch so background appcast checks run on schedule.
        UpdaterController.shared.relaunch.activeWork = { [weak controller, weak onboardingParakeet] in
            guard let controller else { return nil }
            if controller.isRecording { return .dictation }
            if controller.isWorking { return .processing }
            if controller.replaying { return .paste }
            if controller.meetingStore.isRecording { return .meeting }
            if controller.meetingOperation || controller.meetingStore.isFinalizing { return .savingMeeting }
            if controller.meetingStore.isTranscribing { return .transcript }
            if controller.meetingStore.notesGenerationID != nil { return .notes }
            if controller.modelPreparation.preparing || onboardingParakeet?.preparing == true { return .model }
            if controller.analyticsClient.isDeleting { return .deletion }
            return nil
        }
        #if DEBUG
        let forceOnboarding = ProcessInfo.processInfo.arguments.contains("-ovf-force-onboarding")
        #else
        let forceOnboarding = false
        #endif
        if forceOnboarding || !controller.settings.didOnboard {
            DispatchQueue.main.async { [weak self] in self?.showOnboarding() }
        } else {
            // The hotkey must work from the moment the app is running. Before
            // 0.5.1 nothing started the listener on relaunch, so every launch
            // after onboarding came up deaf until the user found Start
            // Dictation in the menu. If the event tap can't start (a
            // permission was revoked since last run), the menu header and the
            // dashboard's Permissions card both show the way back.
            _ = controller.startListening()
            // Survive reboots: a menu-bar utility that vanishes on restart
            // reads as broken. Status-guarded, so this is a no-op when the
            // registration already matches the setting.
            LoginItem.apply(controller.settings.launchAtLogin)
            if openDashboard {
                DispatchQueue.main.async { [weak self] in self?.dashboard.showOnLaunch() }
            }
        }
    }

    /// Clicking the Dock icon (or reopening the app) brings up the dashboard —
    /// the thing a Dock icon is expected to do. During first run it re-presents
    /// onboarding instead, so the setup flow is never stranded behind the Dock.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showMainWindow()
        // We chose a specific window. Don't also let AppKit reopen a results
        // window or a panel just because it happens to be the front window.
        return false
    }

    func showMainWindow() {
        if controller.settings.didOnboard {
            dashboard.show()
        } else {
            showOnboarding()
        }
    }

    func showOnboarding() {
        if let onboardingWindow {
            if NSApp.isHidden { NSApp.unhide(nil) }
            if onboardingWindow.isMiniaturized { onboardingWindow.deminiaturize(nil) }
            onboardingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 470),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Welcome to OpenVoiceFlow"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: OnboardingView(
            controller: controller, parakeet: onboardingParakeet, showDashboard: dashboard.show))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindow = window
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === onboardingWindow {
            onboardingParakeet.cancel()
        }
    }

    private func showRewriteRecovery(_ issue: RewriteRecoveryIssue) {
        let panel = rewriteRecoveryWindow ?? NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 400),
            styleMask: [.titled, .closable, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.title = "AI cleanup needs attention"
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: RewriteRecoveryPanelHost(
            controller: controller, issue: issue,
            onDismiss: { [weak self] in self?.rewriteRecoveryWindow?.orderOut(nil) }
        ))
        panel.center()
        rewriteRecoveryWindow = panel
        // Delivery has finished. A nonactivating panel is visible without
        // stealing the editor's focus or pretending a paste was inserted.
        panel.orderFrontRegardless()
    }
}

private struct RewriteRecoveryPanelHost: View {
    @ObservedObject var controller: AppController
    let issue: RewriteRecoveryIssue
    let onDismiss: () -> Void
    var body: some View {
        RewriteRecoveryView(issue: issue, checking: controller.cloudChecking,
                            modelOverride: controller.settings.cleanupModelOverride,
                            canCheck: !controller.isRecording && !controller.isWorking,
                            onCheck: { key, model in
            guard !controller.isRecording && !controller.isWorking else { return }
            if let key { controller.provideCloudKey(key, for: issue.backend, modelOverride: model) }
            else { controller.chooseBackend(issue.backend, modelOverride: model) }
        }, onDismiss: onDismiss)
    }
}

extension Notification.Name {
    /// Posted by onboarding's welcome step: the menu-bar glyph waves once so
    /// "I live up there" has something to point at. MenuBarLabel owns the
    /// animator, so it does the playing.
    static let ovfPlayHello = Notification.Name("ovfPlayHello")
}

/// The template status icon, animated while listening/working (design 02).
private struct MenuBarLabel: View {
    @ObservedObject var controller: AppController
    @ObservedObject var icon: StatusIconAnimator
    let dashboard: DashboardPresenter
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(nsImage: icon.image)
            .onAppear {
                icon.set(controller.iconState)
                dashboard.connect { [openWindow] in openWindow(id: "dashboard") }
            }
            .onChange(of: controller.iconState) { icon.set($0) }
            .onReceive(NotificationCenter.default.publisher(for: .ovfPlayHello)) { _ in
                icon.playHello()
            }
    }
}

/// The dropdown, item-for-item from the design (phase 02 §2). System menu
/// rendering (menu-style MenuBarExtra) keeps it HIG-native; the design's
/// custom blur panel is a later window-style upgrade if ever wanted.
private struct MenuContent: View {
    @ObservedObject private var updater = UpdaterController.shared
    @ObservedObject var controller: AppController
    let showOnboarding: () -> Void
    let showDashboard: () -> Void

    init(controller: AppController, showOnboarding: @escaping () -> Void, showDashboard: @escaping () -> Void) {
        self.showDashboard = showDashboard
        self.controller = controller
        self.showOnboarding = showOnboarding
    }

    /// The models the design's picker offers (WhisperKit names + sizes).
    private static let models: [(id: String, label: String)] = [
        ("tiny", "tiny — 39 MB"),
        ("small", "small — 466 MB"),
        ("medium", "medium — 1.5 GB"),
        ("large-v3-v20240930", "large-v3-turbo — 1.6 GB"),
    ]

    var body: some View {
        // 1. Header (non-interactive state summary).
        Text(headerTitle)
        Text(headerSubtitle)
        if controller.muse.consent != nil { Text("Live dictation · Meta") }
        Divider()

        // 3–4. Primary actions. Listening starts itself at launch, so there is
        // no Start/Stop toggle — Pause is the one deliberate off-switch. The
        // recovery button appears only in the state that needs it: the tap
        // failed to start (a permission was revoked), which auto-start can't
        // fix on its own.
        if !controller.isListening && !controller.isPaused {
            Button("Turn On Dictation") { _ = controller.startListening() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
        }
        Toggle("Private dictation", isOn: Binding(get: { controller.privateMode }, set: controller.setPrivateMode))
            .disabled(controller.isWorking || controller.isRecording || controller.replaying)
        Button(controller.isPaused ? "Resume" : "Pause for 1 hour") {
            controller.isPaused ? controller.resume() : controller.pause()
        }
        Divider()

        RewriteModeMenu(controller: controller, tracker: controller.rewriteTargets)
        if let paused = controller.settings.pausedCloudBackend {
            Text("AI cleanup paused — \(cleanupLabel(paused))")
            Button("Fix AI cleanup…") { controller.presentPausedCloudRecovery() }
        }
        // 6. Hotkey picker.
        Menu("Hotkey — \(controller.settings.hotkey.displayName)") {
            ForEach(Hotkey.allCases, id: \.self) { key in
                Toggle(isOn: .constant(controller.settings.hotkey == key)) {
                    Text(key == .fn ? "\(key.displayName)  (default)" : key.displayName)
                }
                .onTapGesture { controller.updateHotkey(key) }
            }
            Divider()
            Text("Hold to talk · release to transcribe")
        }

        // 7. Model picker.
        Menu("Model — \(LocalModel(rawValue: controller.settings.whisperModel)?.name ?? "Manage in Settings")") {
            ForEach(Self.models, id: \.id) { model in
                Button {
                    controller.modelPreparation.choose(model.id, controller: controller)
                } label: {
                    if controller.settings.whisperModel == model.id {
                        Label(model.label, systemImage: "checkmark")
                    } else {
                        Label(model.label, systemImage: LocalModel(rawValue: model.id)?.symbolName ?? "mic.fill")
                    }
                }
            }
            Divider()
            Button("Compare models in Settings…") {
                controller.showModelGuide = true
                showDashboard()
            }
        }

        // 8. Cleanup picker (design order: on-device first).
        Menu(cleanupMenuTitle) {
            ForEach([Backend.onDevice, .ollama, .anthropic, .openai, .groq, .openrouter, .none], id: \.self) { backend in
                Button {
                    controller.chooseBackend(backend)
                } label: {
                    if controller.settings.backend == backend {
                        Label(cleanupLabel(backend), systemImage: "checkmark")
                    } else {
                        Text(cleanupLabel(backend))
                    }
                }
            }
            Divider()
            Text("Cloud keys live in your Keychain")
        }
        Divider()

        // 10–11. Windows + updates.
        Button("Open Dashboard…") { showDashboard() }
            .keyboardShortcut("d")
        Button("Setup & Permissions…") { showOnboarding() }
        if let progress = updater.progress {
            Button(progress.label + " — Show Details…") { updater.showUpdateProgress() }
        } else {
            Button("Check for Updates…") { updater.checkForUpdates() }
                .disabled(!updater.canCheckForUpdates)
        }
        Divider()

        // 13. Quit, always last, behind a separator.
        Button("Quit OpenVoiceFlow") {
            Task { @MainActor in
                // Keep the temporary text provider alive through restoration.
                await Paster.waitForPendingPaste()
                NSApplication.shared.terminate(nil)
            }
        }
            .keyboardShortcut("q")
    }

    private var headerTitle: String {
        if let lastError = controller.lastError { return lastError }
        if let until = controller.pausedUntil {
            return "Paused until \(until.formatted(date: .omitted, time: .shortened))"
        }
        if controller.isRecording { return "Listening…" }
        if controller.isWorking { return "Transcribing…" }
        // Before 0.5.1 this said "Ready" even when the key listener was dead.
        if !controller.isListening { return "Dictation is off" }
        return "Ready"
    }

    private var headerSubtitle: String {
        if controller.lastError == "Microphone unavailable" { return "Pick an input in Sound settings" }
        if controller.lastError != nil {
            return "Review the error above or open Dashboard Settings"
        }
        if controller.isPaused { return "Hotkey ignored while paused" }
        if controller.isRecording { return "Release to transcribe" }
        if controller.isWorking {
            return "Processing dictation"
        }
        if controller.settings.pausedCloudBackend != nil { return "Raw dictation · AI cleanup paused" }
        if !controller.isListening { return "Check Setup & Permissions below" }
        return "Hold \(controller.settings.hotkey.glyph) to dictate"
    }

    private var cleanupMenuTitle: String {
        if let paused = controller.settings.pausedCloudBackend {
            return "Cleanup — Paused (\(cleanupLabel(paused)))"
        }
        return "Cleanup — \(cleanupLabel(controller.settings.backend))"
    }

    private func cleanupLabel(_ backend: Backend) -> String {
        switch backend {
        case .onDevice: return NativeRewrite.available ? "On-device (Apple)" : "On-device (unavailable)"
        case .ollama: return "On-device · Ollama"
        case .anthropic: return "Anthropic"
        case .openai: return "OpenAI"
        case .groq: return "Groq"
        case .openrouter: return "OpenRouter"
        case .none: return "None — raw transcript"
        }
    }
}
