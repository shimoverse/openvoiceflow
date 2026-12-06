import AppKit
import Foundation

struct Settings { enum Style: String { case `default`, code, email, casual, formal } }

@main @MainActor struct RemainingStoreContracts {
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ovf-remaining-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let malformed = Data("synthetic-malformed".utf8)
        let identityURL = dir.appending(path: AnalyticsIdentityStore.fileName)
        try malformed.write(to: identityURL)
        let identity = AnalyticsIdentityStore(directory: dir)
        precondition(identity.storageFailed, "malformed identity must be flagged before sync")
        precondition((try? Data(contentsOf: identityURL)) == malformed)
        identity.identity.displayName = "Synthetic Alias"
        precondition((try? Data(contentsOf: identityURL)) == malformed, "nickname must not replace original identity")

        let countersURL = dir.appending(path: "usage_counters.json")
        try malformed.write(to: countersURL)
        let counters = UsageCounters(directory: dir)
        precondition(counters.storageFailed)
        counters.record(.paneHome)
        counters.reset()
        precondition((try? Data(contentsOf: countersURL)) == malformed, "record/reset must not erase counters")
        precondition(UsageCounters(directory: dir).storageFailed)

        let checkedURL = dir.appending(path: "referral_pasteboard_checked.json")
        let attributionURL = dir.appending(path: "referral_attribution.json")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("openvoiceflow-ref:v1:referrer:signature", forType: .string)
        try malformed.write(to: checkedURL)
        ReferralAttributionCapture.captureIfNeeded(ownDeviceId: "self", directory: dir, pasteboard: board)
        precondition((try? Data(contentsOf: checkedURL)) == malformed)
        precondition(!FileManager.default.fileExists(atPath: attributionURL.path), "failed checked flag must skip pasteboard")

        try FileManager.default.removeItem(at: checkedURL)
        try malformed.write(to: attributionURL)
        ReferralAttributionCapture.captureIfNeeded(ownDeviceId: "self", directory: dir, pasteboard: board)
        precondition((try? Data(contentsOf: attributionURL)) == malformed, "uncertain attribution must not be replaced")
        precondition(!FileManager.default.fileExists(atPath: checkedURL.path), "uncertain attribution must not consume once-only check")

        try FileManager.default.removeItem(at: attributionURL)
        ReferralAttributionCapture.captureIfNeeded(ownDeviceId: "self", directory: dir, pasteboard: board)
        precondition(ReferralAttributionCapture.pending(directory: dir) == ReferralAttribution(referredBy: "referrer", sig: "signature"))
        let checked = try Data(contentsOf: checkedURL)
        board.setString("openvoiceflow-ref:v1:other:later", forType: .string)
        ReferralAttributionCapture.captureIfNeeded(ownDeviceId: "self", directory: dir, pasteboard: board)
        precondition((try? Data(contentsOf: checkedURL)) == checked)
        precondition(ReferralAttributionCapture.pending(directory: dir)?.referredBy == "referrer")

        let failedWrite = dir.appending(path: "failed-attribution-write")
        try FileManager.default.createDirectory(at: failedWrite, withIntermediateDirectories: true)
        // The marker arrives after both files are checked, but before the attribution write.
        let marker: () -> String? = {
            try! FileManager.default.createDirectory(at: failedWrite.appending(path: "referral_attribution.json"),
                                                     withIntermediateDirectories: false)
            return "openvoiceflow-ref:v1:referrer:signature"
        }
        ReferralAttributionCapture.captureIfNeeded(ownDeviceId: "self", directory: failedWrite, readMarker: marker)
        precondition(!FileManager.default.fileExists(atPath: failedWrite.appending(path: "referral_pasteboard_checked.json").path),
                     "failed attribution write must not consume once-only check")
        try FileManager.default.removeItem(at: failedWrite.appending(path: "referral_attribution.json"))
        let retryBoard = NSPasteboard.withUniqueName()
        defer { retryBoard.releaseGlobally() }
        retryBoard.clearContents()
        retryBoard.setString("openvoiceflow-ref:v1:referrer:signature", forType: .string)
        ReferralAttributionCapture.captureIfNeeded(ownDeviceId: "self", directory: failedWrite, pasteboard: retryBoard)
        precondition(ReferralAttributionCapture.pending(directory: failedWrite) == ReferralAttribution(referredBy: "referrer", sig: "signature"),
                     "marker remains capturable after a failed write")

        let noMarker = dir.appending(path: "no-marker")
        try FileManager.default.createDirectory(at: noMarker, withIntermediateDirectories: true)
        let emptyBoard = NSPasteboard.withUniqueName()
        defer { emptyBoard.releaseGlobally() }
        emptyBoard.clearContents()
        ReferralAttributionCapture.captureIfNeeded(ownDeviceId: "self", directory: noMarker, pasteboard: emptyBoard)
        precondition(FileManager.default.fileExists(atPath: noMarker.appending(path: "referral_pasteboard_checked.json").path))
        emptyBoard.setString("openvoiceflow-ref:v1:later:signature", forType: .string)
        ReferralAttributionCapture.captureIfNeeded(ownDeviceId: "self", directory: noMarker, pasteboard: emptyBoard)
        precondition(ReferralAttributionCapture.pending(directory: noMarker) == nil,
                     "explicit no-marker first check must never accept a later clipboard")

        let blocked = dir.appending(path: "blocked")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: blocked.appending(path: "referral_pasteboard_checked.json"), withIntermediateDirectories: false)
        ReferralAttributionCapture.captureIfNeeded(ownDeviceId: "self", directory: blocked, pasteboard: board)
        precondition(!FileManager.default.fileExists(atPath: blocked.appending(path: "referral_attribution.json").path),
                     "failed checked-flag write must not consume the pasteboard")
        let linked = dir.appending(path: "linked")
        try FileManager.default.createDirectory(at: linked, withIntermediateDirectories: true)
        let link = linked.appending(path: "referral_pasteboard_checked.json")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "missing-synthetic.json")
        ReferralAttributionCapture.captureIfNeeded(ownDeviceId: "self", directory: linked, pasteboard: board)
        precondition((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == "missing-synthetic.json")
        precondition(!FileManager.default.fileExists(atPath: linked.appending(path: "referral_attribution.json").path))

        let fresh = dir.appending(path: "fresh")
        try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
        let newIdentity = AnalyticsIdentityStore(directory: fresh)
        precondition(!newIdentity.storageFailed)
        precondition(AnalyticsIdentityStore(directory: fresh).identity.deviceId == newIdentity.identity.deviceId)
        let identityBytes = Data(#"{"deviceId":"external","displayName":"External"}"#.utf8)
        try identityBytes.write(to: fresh.appending(path: AnalyticsIdentityStore.fileName))
        newIdentity.identity.displayName = "Unsaved Synthetic"
        precondition(newIdentity.storageFailed)
        precondition((try? Data(contentsOf: fresh.appending(path: AnalyticsIdentityStore.fileName))) == identityBytes)
        let newCounters = UsageCounters(directory: fresh)
        newCounters.record(.paneHome)
        precondition(UsageCounters(directory: fresh).payload["pane.home"] == 1)
        let external = Data(#"{"pane.home":99}"#.utf8)
        try external.write(to: fresh.appending(path: "usage_counters.json"))
        newCounters.record(.paneHome)
        precondition(newCounters.storageFailed)
        precondition((try? Data(contentsOf: fresh.appending(path: "usage_counters.json"))) == external)
        print("Remaining local stores preserve failed reads and changed files; fresh state round-trips")
    }
}
