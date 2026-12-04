import AppKit
import ApplicationServices

/// Best-effort tree preparation, never evidence that a field accepts paste.
/// No field/text/clipboard reads and no work in the hotkey or recording path.
final class ElectronAccessibilityPrewarmer {
    struct Access {
        let frontmost: () -> DestinationApplication?
        let trusted: () -> Bool
        let request: (DestinationApplication) -> AXError

        static let live = Access(frontmost: DestinationAccess.live.frontmost,
                                 trusted: DestinationAccess.live.trusted, request: { expected in
            // Recheck immediately at the OS boundary; never activate an app.
            guard AXIsProcessTrusted(), DestinationAccess.live.frontmost() == expected else { return .cannotComplete }
            let app = AXUIElementCreateApplication(expected.processID)
            guard AXUIElementSetMessagingTimeout(app, 0.1) == .success else { return .cannotComplete }
            return AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        })
    }

    // Deliberately evidence-scoped. Do not infer Electron from app names or
    // expand this to every running app. VS Code 1.149.0 was device-verified.
    private static let supportedBundles: Set<String> = ["com.microsoft.VSCode"]
    private static let queue = DispatchQueue(label: "app.openvoiceflow.electron-accessibility", qos: .utility)
    private let access: Access
    private let notifications: NotificationCenter
    private let enqueue: (@escaping () -> Void) -> Void
    private var observer: NSObjectProtocol?
    private let lock = NSLock()
    private var enabled = false
    private var generation = 0
    // Includes failed/unsupported requests. No retry loop and no persistence.
    // Keeping PIDs for this controller's lifetime errs toward skipping PID reuse.
    private var attemptedPIDs: Set<pid_t> = []

    init(access: Access = .live,
         notifications: NotificationCenter = NSWorkspace.shared.notificationCenter,
         enqueue: @escaping (@escaping () -> Void) -> Void = { work in queue.async(execute: work) }) {
        self.access = access
        self.notifications = notifications
        self.enqueue = enqueue
        observer = notifications.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                             object: nil, queue: .main) { [weak self] _ in
            self?.prepareFrontmost()
        }
    }

    deinit { if let observer { notifications.removeObserver(observer) } }

    /// Caller supplies autoPaste && prepareVSCodeAccessibility, including at startup.
    func setEnabled(_ enabled: Bool) {
        lock.withLock {
            self.enabled = enabled
            generation += 1
        }
        // Also covers the already-frontmost app at startup and enabling the
        // preference without another activation. Off cancels queued requests.
        if enabled { prepareFrontmost() }
    }

    private func prepareFrontmost() {
        let state = lock.withLock { (enabled, generation) }
        guard state.0, access.trusted(), let candidate = access.frontmost(), candidate.processID > 0,
              let bundle = candidate.bundleID, Self.supportedBundles.contains(bundle) else { return }
        enqueue { [weak self] in
            guard let self else { return }
            guard self.access.trusted(), self.access.frontmost() == candidate else { return }
            let shouldRequest = self.lock.withLock {
                guard self.enabled, self.generation == state.1 else { return false }
                return self.attemptedPIDs.insert(candidate.processID).inserted
            }
            guard shouldRequest else { return }
            // The request is now committed. Off cancels queued jobs, but cannot
            // retract this bounded in-flight call. Never write false: another
            // assistive app may rely on the tree. Do not block the UI on AX.
            // A success only acknowledges the request: tree construction can
            // take seconds. Never wait, poll for readiness, or bless a take.
            // The 100 ms AX call runs on a serial worker, outside the main actor.
            _ = self.access.request(candidate)
        }
    }
}
