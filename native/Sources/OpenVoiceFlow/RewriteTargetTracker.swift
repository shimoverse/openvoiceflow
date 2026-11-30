import AppKit
import Combine

/// An immutable, named app choice, not a browser site/composer classification.
struct RewriteAppTarget: Equatable {
    let bundleID: String
    let name: String
    let processID: pid_t
    var lastActive = false
    var title: String { "Rewrite mode — \(name) (\(bundleID))" }
    var disclosure: String {
        lastActive ? "Last active app before OpenVoiceFlow. Applies to all its windows and browser tabs."
                   : "Applies only to this named app, across all its windows and browser tabs."
    }
}

/// Track activation rather than querying frontmost again from a menu action:
/// opening our own UI can make OpenVoiceFlow the frontmost application.
@MainActor final class RewriteTargetTracker: ObservableObject {
    @Published private(set) var selection: RewriteAppTarget?
    private var lastExternal: RewriteAppTarget?
    private var observer: NSObjectProtocol?
    private let center: NotificationCenter
    private let ownBundleID: String
    private let ownPID: pid_t

    init(observe: Bool = true, ownBundleID: String = Bundle.main.bundleIdentifier ?? "app.openvoiceflow",
         ownPID: pid_t = ProcessInfo.processInfo.processIdentifier) {
        self.ownBundleID = ownBundleID
        self.ownPID = ownPID
        center = NSWorkspace.shared.notificationCenter
        guard observe else { return }
        if let app = NSWorkspace.shared.frontmostApplication {
            activated(bundleID: app.bundleIdentifier, name: app.localizedName, processID: app.processIdentifier)
        }
        observer = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self?.activated(bundleID: app?.bundleIdentifier, name: app?.localizedName, processID: app?.processIdentifier ?? 0)
            }
        }
    }
    deinit { if let observer { center.removeObserver(observer) } }

    func activated(bundleID: String?, name: String?, processID: pid_t) {
        if processID == ownPID || bundleID == ownBundleID || bundleID == "app.openvoiceflow" {
            selection = lastExternal.map { var target = $0; target.lastActive = true; return target }
            return
        }
        guard let bundleID, !bundleID.isEmpty, processID > 0 else {
            lastExternal = nil
            selection = nil
            return
        }
        let target = RewriteAppTarget(bundleID: bundleID, name: name ?? bundleID, processID: processID)
        lastExternal = target
        selection = target
    }
}
