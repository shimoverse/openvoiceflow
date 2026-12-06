import AppKit
import SwiftUI

// Compile the actual ShareView without constructing the app or making requests.
@MainActor final class AppController: ObservableObject {
    let settings = Settings()
    let referralClient = ReferralClient()
    let analyticsIdentity = AnalyticsIdentityStore()
    let usageCounters = UsageCounters()
}
struct Settings { var shareAnalytics = true }
@MainActor final class ReferralClient: ObservableObject {
    @Published var link: ReferralLink?
    @Published var isLoadingLink = false
    @Published var linkError: String?
    @Published var stats: ReferralStats?
    @Published var isLoadingStats = false
    @Published var statsError: String?
    func ensureLink(deviceId: String) async {}
    func fetchLink(deviceId: String) async {}
    func fetchStats(deviceId: String) async {}
}
struct ReferralLink { let url = URL(string: "https://example.invalid")! }
struct ReferralStats { var clicks = 0; var installs = 0 }
@MainActor final class AnalyticsIdentityStore: ObservableObject {
    @Published var storageFailed = false
    let identity = AnalyticsIdentity()
}
struct AnalyticsIdentity { let deviceId = "synthetic" }
@MainActor final class UsageCounters {
    enum Event { case referralLinkShared }
    func record(_ event: Event) {}
}
struct SheetOutsideClickDismissal: View {
    let onOutsideClick: () -> Void
    var body: some View { EmptyView() }
}
enum DT {
    static let inkDark = Color.white
    static let inkLight = Color.black
    static let ink2Dark = Color.gray
    static let ink2Light = Color.gray
    static let emberDark = Color.orange
    static let emberLight = Color.orange
    static let emberWave = Color.orange
}
