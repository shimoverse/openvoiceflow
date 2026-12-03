import AppKit

/// Presentation only: a take's processing state remains visible until it finishes.
/// Copy-required text remains available through Review results after this notice fades.
enum HUDPresentationPolicy {
    enum Kind {
        case processing
        case recording
        case routineReceipt
        case copyRequired
        case shortNudge
        case actionableError
    }

    static func dwell(for kind: Kind) -> Double {
        switch kind {
        case .routineReceipt: return 0.8
        case .copyRequired: return 2.0
        case .shortNudge: return 1.2
        case .actionableError: return 6.0
        case .recording, .processing: return 0 // Event-driven, never auto-hidden.
        }
    }

    static func letsMouseThrough(_ kind: Kind) -> Bool { kind != .actionableError }

    static func width(for kind: Kind) -> CGFloat {
        switch kind {
        case .processing: return 172
        case .recording: return 340
        case .routineReceipt, .copyRequired: return 420
        case .shortNudge: return 244
        case .actionableError: return 330
        }
    }

    /// Anchor to the visible screen, which already excludes the Dock and menu bar.
    static func origin(in visibleFrame: CGRect, size: CGSize) -> CGPoint {
        CGPoint(x: max(visibleFrame.minX, visibleFrame.maxX - size.width - 20),
                y: min(visibleFrame.maxY - size.height, visibleFrame.minY + 24))
    }
}
