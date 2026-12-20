import AppKit
import SwiftUI

/// Launching at login stays in the menu bar. Finder launches and every
/// update relaunch reopen the dashboard.
enum DashboardLaunch {
    static let scheduledCheckKey = "OVFLastScheduledUpdateCheck"
    static let successfulCheckKey = "OVFLastSuccessfulUpdateCheck"

    static func isLogin(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == kAEOpenApplication else { return false }
        let reason = event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        return reason == keyAELaunchedAsLogInItem || reason == keyAELaunchedAsServiceItem
    }

    static func shouldOpen(login: Bool, defaults: UserDefaults = .standard) -> Bool {
        // Previous versions wrote this marker before an unattended install.
        // Consume it without suppressing the new version's dashboard.
        defaults.removeObject(forKey: "OVFBackgroundInstall")
        return !login
    }
}

/// Requests can arrive before SwiftUI supplies its openWindow action, or
/// before the new scene has an AppKit window. Hold the request until both
/// are ready. Never choose an arbitrary window (the HUD is a window too).
@MainActor
final class DashboardPresenter {
    private var openScene: (() -> Void)?
    private weak var window: NSWindow?
    private var requested = false
    private var activateAfterLaunch = false

    func connect(_ open: @escaping () -> Void) {
        openScene = open
        if requested { show() }
    }

    func showOnLaunch() {
        activateAfterLaunch = true
        show()
    }

    func show() {
        requested = true
        let hidden = NSApp.isHidden
        if hidden { NSApp.unhide(nil) }
        if let window, hidden || window.isVisible || window.isMiniaturized {
            present(window)
        } else {
            openScene?()
        }
    }

    func attached(_ window: NSWindow) {
        self.window = window
        guard requested else { return }
        // Finish attaching the hosting view before asking it to be key.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.requested, self.window === window else { return }
            self.present(window)
        }
    }

    private func present(_ window: NSWindow) {
        requested = false
        let launch = activateAfterLaunch
        activateAfterLaunch = false
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        window.attachedSheet?.makeKeyAndOrderFront(nil)
        if launch && !NSApp.isActive {
            // Activation is asynchronous, and the installer may have left
            // another app active. Give AppKit a moment, then ask Launch
            // Services once to activate this running app if still needed.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self, weak window] in
                guard let self, let window, self.window === window,
                      window.isVisible, !window.isMiniaturized, !NSApp.isActive else { return }
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                configuration.addsToRecentItems = false
                configuration.createsNewApplicationInstance = false
                configuration.allowsRunningApplicationSubstitution = false
                NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
            }
        }
    }
}

/// Tell AppKit which window belongs to the SwiftUI dashboard scene.
struct DashboardWindowReader: NSViewRepresentable {
    let presenter: DashboardPresenter

    final class Reader: NSView {
        weak var presenter: DashboardPresenter?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { presenter?.attached(window) }
        }
    }

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.presenter = presenter
        return view
    }
    func updateNSView(_ view: Reader, context: Context) {}
}
