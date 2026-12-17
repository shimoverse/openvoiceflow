import AppKit
import ApplicationServices

@main struct ElectronAccessibilityContracts {
    static func main() {
        let vscode = DestinationApplication(bundleID: "com.microsoft.VSCode", processID: 7100)
        var front: DestinationApplication? = vscode
        var trusted = true
        var requests: [DestinationApplication] = []
        var jobs: [() -> Void] = []
        var result = AXError.success
        let notifications = NotificationCenter()
        let access = ElectronAccessibilityPrewarmer.Access(
            frontmost: { front }, trusted: { trusted }, request: { app in
                requests.append(app)
                return result
            })
        var warmer: ElectronAccessibilityPrewarmer? = ElectronAccessibilityPrewarmer(
            access: access, notifications: notifications, enqueue: { jobs.append($0) })
        func drain() { while !jobs.isEmpty { jobs.removeFirst()() } }
        func activate() {
            // Ignore stale notification payloads; select the actual frontmost app.
            notifications.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        }
        activate(); drain()
        precondition(requests.isEmpty && jobs.isEmpty, "default-off service must do no preparation")
        warmer!.setEnabled(true)
        precondition(requests.isEmpty && !jobs.isEmpty, "startup must queue work, never perform AX on the caller/audio path")
        drain()
        precondition(requests == [vscode], "already-frontmost VS Code must warm without waiting for another activation")
        for _ in 0..<10 { activate() }
        drain()
        precondition(requests.count == 1, "one request per PID, even after successful requests")

        front = DestinationApplication(bundleID: vscode.bundleID, processID: 7101)
        result = .cannotComplete
        activate(); drain(); activate(); drain()
        precondition(requests.count == 2, "new PID is eligible; timeout/failure must not trigger repeated requests")
        front = DestinationApplication(bundleID: vscode.bundleID, processID: 7102)
        result = .attributeUnsupported
        activate(); drain(); activate(); drain()
        precondition(requests.count == 3, "unsupported attribute is also attempted only once")

        for candidate in [nil,
                          DestinationApplication(bundleID: nil, processID: 7200),
                          DestinationApplication(bundleID: "com.apple.TextEdit", processID: 7201),
                          DestinationApplication(bundleID: "com.microsoft.VSCode.helper", processID: 7202),
                          DestinationApplication(bundleID: "com.microsoft.VSCodeInsiders", processID: 7203),
                          DestinationApplication(bundleID: vscode.bundleID, processID: 0),
                          DestinationApplication(bundleID: vscode.bundleID, processID: -1)] {
            front = candidate; activate(); drain()
        }
        precondition(requests.count == 3, "only exact evidenced bundle IDs with positive PIDs may be requested")

        let next = DestinationApplication(bundleID: vscode.bundleID, processID: 7300)
        front = next
        warmer!.setEnabled(false); activate(); drain()
        precondition(requests.count == 3, "effective preference off must suppress requests")
        warmer!.setEnabled(true)
        warmer!.setEnabled(false)
        drain()
        precondition(requests.count == 3, "turning off must cancel queued work")
        warmer!.setEnabled(true)
        trusted = false; drain(); activate(); drain()
        precondition(requests.count == 3, "revoked or missing trust must suppress requests, with no permission prompt")
        trusted = true
        activate()
        front = DestinationApplication(bundleID: "qa.other", processID: next.processID)
        drain()
        precondition(requests.count == 3, "queued work must recheck bundle identity, not just PID")
        front = next
        activate()
        front = DestinationApplication(bundleID: vscode.bundleID, processID: 7301)
        drain()
        precondition(requests.count == 3, "queued work must not follow focus to another PID")
        front = DestinationApplication(bundleID: "qa.other", processID: next.processID)
        activate(); drain()
        precondition(requests.count == 3, "PID equality alone cannot identify the intended app")
        front = next; activate(); drain()
        precondition(requests.last == next && requests.count == 4, "skipped work must not consume an attempt")
        front = DestinationApplication(bundleID: vscode.bundleID, processID: 7350)
        activate()
        warmer!.setEnabled(false)
        warmer!.setEnabled(true)
        jobs.removeFirst()()
        precondition(requests.count == 4, "off/on must not resurrect a queued request from the old preference generation")
        drain()
        precondition(requests.count == 5, "new preference generation may prepare the current app")
        front = DestinationApplication(bundleID: vscode.bundleID, processID: 7400)
        activate()
        warmer = nil
        drain(); activate(); drain()
        precondition(requests.count == 5, "deinit must remove the observer and discard queued work")
        print("PASS: initial frontmost, activation, exact allowlist, off-thread scheduling, preference/trust/focus races, once-per-PID failures, observer cleanup")

        let requested = DispatchSemaphore(value: 0)
        let background = ElectronAccessibilityPrewarmer(access: .init(frontmost: { vscode }, trusted: { true }, request: { _ in
            precondition(!Thread.isMainThread, "the production scheduler must never make AX requests on the audio/UI thread")
            requested.signal()
            return .success
        }), notifications: NotificationCenter())
        background.setEnabled(true)
        precondition(requested.wait(timeout: .now() + 2) == .success)
        print("PASS: production scheduler performs the injected request off the main thread")

        let started = DispatchSemaphore(value: 0)
        let finish = DispatchSemaphore(value: 0)
        let worker = DispatchQueue(label: "test.vscode.in-flight")
        let inFlight = ElectronAccessibilityPrewarmer(access: .init(
            frontmost: { vscode }, trusted: { true }, request: { _ in
                started.signal()
                precondition(finish.wait(timeout: .now() + 2) == .success,
                             "turning off must not wait for an already-committed AX request")
                return .success
            }), notifications: NotificationCenter(), enqueue: { work in worker.async(execute: work) })
        inFlight.setEnabled(true)
        precondition(started.wait(timeout: .now() + 2) == .success)
        inFlight.setEnabled(false)
        finish.signal()
        worker.sync {}
        inFlight.setEnabled(true)
        worker.sync {}
        precondition(started.wait(timeout: .now()) == .timedOut,
                     "re-enabling after an in-flight request must not retry or undo that PID")
        print("PASS: disabling does not block in-flight AX or undo/retry an already-attempted tree")

        // A successful request is not focus evidence. Never salvage an early
        // unverified take using a field discovered after recording started.
        var focus: DestinationFocus?
        let destinationAccess = DestinationAccess(frontmost: { vscode }, focused: { _ in focus }, pasteAtCursor: { false })
        func event() -> DictationDestination {
            .init(bundleID: vscode.bundleID, processID: vscode.processID, appName: "Synthetic VS Code", clipboardVersion: 0)
        }
        let early = event().captureFocusedFieldAtStart(using: destinationAccess)
        let window = AXUIElementCreateApplication(7500)
        let field = AXUIElementCreateApplication(7501)
        focus = DestinationFocus(window: window, field: field, role: "AXTextArea", subrole: nil, editable: true, enabled: true)
        precondition(early.validatedAtRelease(using: destinationAccess).deliveryFailure(using: destinationAccess) == .fieldUnverified,
                     "late tree readiness must never claim first-take success")
        let ready = event().captureFocusedFieldAtStart(using: destinationAccess).validatedAtRelease(using: destinationAccess)
        precondition(ready.deliveryFailure(using: destinationAccess) == nil, "subsequent verified take uses the unchanged production gate")
        for rejected in [
            DestinationFocus(window: window, field: field, role: "AXTextField", subrole: "AXSecureTextField", editable: true, enabled: true),
            DestinationFocus(window: window, field: field, role: "AXTextArea", subrole: nil, editable: false, enabled: true),
            DestinationFocus(window: window, field: field, role: "AXTextArea", subrole: nil, editable: true, enabled: false)
        ] {
            focus = rejected
            precondition(ready.deliveryFailure(using: destinationAccess) == .unsafeField)
            precondition(event().captureFocusedFieldAtStart(using: destinationAccess).validatedAtRelease(using: destinationAccess)
                .deliveryFailure(using: destinationAccess) == .unsafeField)
        }
        focus = DestinationFocus(window: window, field: AXUIElementCreateApplication(7502), role: "AXTextArea", subrole: nil, editable: true, enabled: true)
        precondition(ready.deliveryFailure(using: destinationAccess) == .targetChanged)
        focus = DestinationFocus(window: AXUIElementCreateApplication(7503), field: field, role: "AXTextArea", subrole: nil, editable: true, enabled: true)
        precondition(ready.deliveryFailure(using: destinationAccess) == .targetChanged)
        print("PASS: late readiness stays copy-only; warmed fields still require editability, nonsecure role, same window and field")
    }
}
