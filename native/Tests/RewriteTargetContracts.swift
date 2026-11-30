import AppKit

@main struct RewriteTargetContracts {
    @MainActor static func main() {
        let tracker = RewriteTargetTracker(observe: false, ownBundleID: "app.openvoiceflow", ownPID: 8000)
        precondition(tracker.selection == nil)
        tracker.activated(bundleID: "com.apple.Safari", name: "Safari", processID: 8100)
        let captured = tracker.selection!
        precondition(captured.bundleID == "com.apple.Safari" && captured.name == "Safari" && !captured.lastActive)
        tracker.activated(bundleID: "app.openvoiceflow", name: "OpenVoiceFlow", processID: 8000)
        precondition(tracker.selection?.bundleID == captured.bundleID && tracker.selection?.lastActive == true)
        precondition(tracker.selection!.disclosure.contains("Last active app") && tracker.selection!.title.contains("Safari") && tracker.selection!.title.contains("com.apple.Safari"))
        tracker.activated(bundleID: "com.google.Chrome", name: "Google Chrome", processID: 8200)
        precondition(captured.bundleID == "com.apple.Safari", "an open menu action must retain its disclosed value")
        precondition(tracker.selection?.bundleID == "com.google.Chrome")
        tracker.activated(bundleID: nil, name: "Unknown", processID: 8300)
        precondition(tracker.selection == nil)
        tracker.activated(bundleID: "app.openvoiceflow", name: "OpenVoiceFlow", processID: 8000)
        precondition(tracker.selection == nil, "unidentified app must not resurrect stale browser selection")
        tracker.activated(bundleID: "", name: "Unknown", processID: 8300)
        precondition(tracker.selection == nil)
        print("PASS: named browser snapshot, last-active disclosure, switch after capture, self/unknown/empty fail closed")
    }
}
