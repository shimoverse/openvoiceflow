import AppKit

@main struct HUDInteractionContracts {
    static func main() {
        precondition(HUDPresentationPolicy.dwell(for: .routineReceipt) <= 1.0,
                     "routine feedback must not block the next action")
        precondition(HUDPresentationPolicy.dwell(for: .copyRequired) <= 2.5,
                     "copy fallback must clear promptly; Review results retains the text")
        precondition(HUDPresentationPolicy.dwell(for: .shortNudge) <= 1.5)
        precondition(HUDPresentationPolicy.dwell(for: .actionableError) >= 4.0,
                     "an actionable error needs time to read and click")
        precondition(HUDPresentationPolicy.letsMouseThrough(.routineReceipt))
        precondition(HUDPresentationPolicy.letsMouseThrough(.copyRequired))
        precondition(HUDPresentationPolicy.letsMouseThrough(.shortNudge))
        precondition(HUDPresentationPolicy.letsMouseThrough(.processing))
        precondition(!HUDPresentationPolicy.letsMouseThrough(.actionableError),
                     "the explicit error action must remain clickable")
        let visible = CGRect(x: -1920, y: 26, width: 1920, height: 1054)
        let compact = HUDPresentationPolicy.origin(in: visible, size: CGSize(width: 172, height: 38))
        let expanded = HUDPresentationPolicy.origin(in: visible, size: CGSize(width: 420, height: 38))
        precondition(HUDPresentationPolicy.width(for: .recording) == 340)
        precondition(HUDPresentationPolicy.width(for: .routineReceipt) == 420)
        precondition(compact.x == -192 && expanded.x == -440,
                     "every HUD width must share the same 20-point bottom-right anchor")
        precondition(compact.y == 50 && expanded.y == 50,
                     "the HUD must clear the Dock via visibleFrame")
        print("PASS: fast receipts, retained errors, pointer passthrough, bottom-right anchoring")
    }
}
