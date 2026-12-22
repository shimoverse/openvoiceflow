import SwiftUI
import AppKit

/// Standalone menu-bar app. No real OpenVoiceFlow data, mic, services or
/// network. Exercise the real presenter and SwiftUI window lifecycle.
@main
struct DashboardFixture: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate

    var body: some Scene {
        MenuBarExtra {
            Text("OpenVoiceFlow window test")
        } label: {
            TestLabel(dashboard: delegate.dashboard)
        }
        Window("OVF Dashboard Fixture", id: "dashboard") {
            Text("Test dashboard").frame(width: 400, height: 200)
                .background(DashboardWindowReader(presenter: delegate.dashboard))
        }
        .windowResizability(.contentSize)
    }
}

private struct TestLabel: View {
    let dashboard: DashboardPresenter
    @Environment(\.openWindow) var openWindow
    var body: some View {
        Image(systemName: "rectangle")
            .onAppear { dashboard.connect { [openWindow] in openWindow(id: "dashboard") } }
    }
}

@MainActor
final class Delegate: NSObject, NSApplicationDelegate {
    let dashboard = DashboardPresenter()
    private var windows: [NSWindow] { NSApp.windows.filter { $0.title == "OVF Dashboard Fixture" && $0.isVisible } }

    func applicationDidFinishLaunching(_ note: Notification) {
        if !CommandLine.arguments.contains("--accessory") { NSApp.setActivationPolicy(.regular) }
        Task { @MainActor in
            do { try await self.run() }
            catch { print("FAIL fixture: \(error)"); exit(1) }
        }
    }

    func run() async throws {
        let key = "ovf-window-test-\(UUID())"
        let defaults = UserDefaults(suiteName: key)!
        let now = Date()
        func check(_ value: Bool, _ reason: String) {
            if !value { print("FAIL \(reason)"); exit(1) }
        }
        func launch(login: Bool = false, build: String = "67") -> Bool {
            DashboardLaunch.shouldOpen(login: login, build: build, defaults: defaults, now: now)
        }
        let event = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: kAEOpenApplication,
                                           targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        check(!DashboardLaunch.isLogin(event), "normal launch")
        event.setParam(NSAppleEventDescriptor(enumCode: keyAELaunchedAsLogInItem), forKeyword: keyAEPropData)
        check(DashboardLaunch.isLogin(event), "login event")
        check(!launch(login:true) && launch(), "login versus manual")
        DashboardLaunch.markBackgroundInstall(build: "67", defaults: defaults, now: now)
        check(!launch() && defaults.object(forKey:"OVFBackgroundInstall") == nil,
              "matching automatic-update relaunch is quiet and consumes its receipt")
        check(launch(), "subsequent manual relaunch remains visible")
        DashboardLaunch.markBackgroundInstall(build: "68", defaults: defaults, now: now)
        check(launch(), "failed install with a different target build must open")
        DashboardLaunch.markBackgroundInstall(build: "67", defaults: defaults, now: now.addingTimeInterval(-301))
        check(launch(), "stale receipt must not hide a normal launch")
        DashboardLaunch.markBackgroundInstall(build: "67", defaults: defaults, now: now)
        DashboardLaunch.clearBackgroundInstall(defaults: defaults)
        check(launch(), "cancelled install must open normally")
        DashboardLaunch.markBackgroundInstall(build: "67", defaults: defaults, now: now)
        check(!launch(login: true) && launch(), "login consumes an unattended receipt")

        // Older timestamp-based migration heuristics must not hide an update.
        defaults.removePersistentDomain(forName:key)
        defaults.set(now.addingTimeInterval(-15), forKey: DashboardLaunch.scheduledCheckKey)
        defaults.set(now.addingTimeInterval(-14), forKey: DashboardLaunch.successfulCheckKey)
        check(launch(), "recent automatic update check must not suppress dashboard")
        check(!launch(login: true), "ordinary login must stay quiet")
        defaults.removePersistentDomain(forName:key)
        let early = DashboardPresenter()
        var opened = 0
        early.show()
        early.connect { opened += 1 }
        check(opened == 1, "early open should wait for SwiftUI")
        print("PASS login and automatic updates stay quiet; manual launches open; stale receipts and early requests handled")

        if CommandLine.arguments.contains("--policy-only") { exit(0) }

        func verify(_ stage: String) async throws -> NSWindow {
            for _ in 0..<80 {
                try await Task.sleep(for:.milliseconds(50))
                if windows.count == 1, let window = windows.first, window.isKeyWindow, !window.isMiniaturized,
                   NSApp.isActive, !NSApp.isHidden {
                    print("PASS \(stage): one visible key dashboard in the foreground")
                    return window
                }
            }
            print("FAIL \(stage): count=\(windows.count), active=\(NSApp.isActive), hidden=\(NSApp.isHidden), key=\(windows.first?.isKeyWindow == true)")
            exit(1)
        }

        DashboardLaunch.markBackgroundInstall(build: "67", defaults: defaults, now: now)
        if launch() { dashboard.showOnLaunch() }
        try await Task.sleep(for:.milliseconds(650))
        check(windows.isEmpty && !NSApp.isActive,
              "automatic update relaunch must leave the dashboard closed and preserve foreground focus")
        print("PASS unattended update keeps the dashboard closed and preserves foreground focus")
        if launch() { dashboard.showOnLaunch() }
        let first = try await verify("manual update relaunch")
        defaults.removePersistentDomain(forName: key)
        if CommandLine.arguments.contains("--launch-only") {
            print("PASS dashboard fixture")
            exit(0)
        }
        dashboard.show()
        let again = try await verify("already open")
        check(first === again,"duplicate window")
        first.miniaturize(nil)
        try await Task.sleep(for:.milliseconds(650))
        check(first.isMiniaturized, "minimize setup")
        dashboard.show()
        _ = try await verify("minimized")
        try await Task.sleep(for:.milliseconds(600))
        NSApp.hide(nil)
        try await Task.sleep(for:.milliseconds(400))
        check(NSApp.isHidden, "hide setup")
        dashboard.show()
        _ = try await verify("hidden")
        first.close()
        try await Task.sleep(for:.milliseconds(400))
        check(windows.isEmpty, "close setup")
        dashboard.show()
        _ = try await verify("closed")
        print("PASS dashboard fixture")
        exit(0)
    }
}
