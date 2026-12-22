import AppKit
import SwiftUI

/// Login and unattended update relaunches stay in the menu bar.
/// Finder launches and manually installed updates reopen the dashboard.
enum DashboardLaunch {
    private static let backgroundInstallKey = "OVFBackgroundInstall"
    static let scheduledCheckKey = "OVFLastScheduledUpdateCheck"
    static let successfulCheckKey = "OVFLastSuccessfulUpdateCheck"

    static func isLogin(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == kAEOpenApplication else { return false }
        let reason = event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        return reason == keyAELaunchedAsLogInItem || reason == keyAELaunchedAsServiceItem
    }

    static func markBackgroundInstall(build: String, defaults: UserDefaults = .standard, now: Date = Date()) {
        defaults.set(["build": build, "date": now], forKey: backgroundInstallKey)
    }

    static func clearBackgroundInstall(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: backgroundInstallKey)
    }

    static func shouldOpen(login: Bool, build: String, defaults: UserDefaults = .standard,
                           now: Date = Date()) -> Bool {
        let marker = defaults.dictionary(forKey: backgroundInstallKey)
        clearBackgroundInstall(defaults: defaults)
        guard !login else { return false }
        // A one-time receipt for the exact installed build. A failed, delayed
        // or cancelled install must not suppress a later ordinary launch.
        guard let date = marker?["date"] as? Date,
              marker?["build"] as? String == build else { return true }
        return !(0..<300).contains(now.timeIntervalSince(date))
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
