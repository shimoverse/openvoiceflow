import AppKit
import SwiftUI

/// Login and an unattended install should leave the current app alone. A
/// manual install, Finder launch, Dock click or menu request should open UI.
enum DashboardLaunch {
    private static let quietInstall = "OVFBackgroundInstall"
    private static let hasLaunchPolicy = "OVFHasDashboardLaunchPolicy"
    static let scheduledCheckKey = "OVFLastScheduledUpdateCheck"
    static let successfulCheckKey = "OVFLastSuccessfulUpdateCheck"

    static func isLogin(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == kAEOpenApplication else { return false }
        let reason = event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        return reason == keyAELaunchedAsLogInItem || reason == keyAELaunchedAsServiceItem
    }

    /// Written only when invoking Sparkle's unattended install block, never
    /// on download. A failed install cannot hide a future ordinary launch.
    static func markBackgroundInstall(build: String, defaults: UserDefaults = .standard, now: Date = Date()) {
        defaults.set(["build": build, "date": now], forKey: quietInstall)
    }

    static func shouldOpen(login: Bool, build: String, defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        let firstLaunch = !defaults.bool(forKey: hasLaunchPolicy)
        if firstLaunch { defaults.set(true, forKey: hasLaunchPolicy) }
        let marker = defaults.dictionary(forKey: quietInstall)
        if marker != nil { defaults.removeObject(forKey: quietInstall) }
        guard !login else { return false }
        if let marker {
            guard let date = marker["date"] as? Date, marker["build"] as? String == build else { return true }
            return !(0..<300).contains(now.timeIntervalSince(date))
        }
        // Older releases cannot mark an unattended install. Only on migration,
        // infer one from a successful check immediately after the scheduled
        // check began. Never suppress a later launch based on those timestamps.
        guard firstLaunch, let started = defaults.object(forKey: scheduledCheckKey) as? Date,
              let verified = defaults.object(forKey: successfulCheckKey) as? Date,
              (0...30).contains(verified.timeIntervalSince(started)),
              (0..<300).contains(now.timeIntervalSince(verified)) else { return true }
        return false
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

    func connect(_ open: @escaping () -> Void) {
        openScene = open
        if requested { show() }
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
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        window.attachedSheet?.makeKeyAndOrderFront(nil)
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
