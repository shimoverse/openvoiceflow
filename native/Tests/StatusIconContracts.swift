import AppKit
import Foundation

@main struct StatusIconContracts {
    @MainActor static func main() async {
        let icon = StatusIconAnimator()
        icon.playHello()
        icon.set(.paused)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(icon.state == .paused, "Reduce Motion must use the static state immediately")
        } else {
            precondition(icon.state == .hello, "welcome animation should finish before drawing the pending state")
            try? await Task.sleep(for: .milliseconds(2300))
            precondition(icon.state == .paused, "welcome animation must show the latest state, not its old snapshot")
        }
        print("PASS: welcome animation retains latest state / respects Reduce Motion")
    }
}
