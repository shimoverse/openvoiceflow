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
            try await self.run()
        }
    }

    func run() async throws {
        let key = "ovf-window-test-\(UUID())"
        let defaults = UserDefaults(suiteName: key)!
        let now = Date()
        func check(_ value: Bool, _ reason: String) {
            if !value { print("FAIL \(reason)"); exit(1) }
        }
        func launch(login: Bool = false, build: String = "54", elapsed: Double = 1) -> Bool {
            DashboardLaunch.shouldOpen(login: login, build: build, defaults: defaults, now: now.addingTimeInterval(elapsed))
        }
        let event = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: kAEOpenApplication,
                                           targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        check(!DashboardLaunch.isLogin(event), "normal launch")
        event.setParam(NSAppleEventDescriptor(enumCode: keyAELaunchedAsLogInItem), forKeyword: keyAEPropData)
        check(DashboardLaunch.isLogin(event), "login event")
        check(!launch(login:true) && launch(), "login versus manual")
        DashboardLaunch.markBackgroundInstall(build:"54", defaults:defaults, now:now)
        check(!launch() && launch(), "one unattended relaunch")
        DashboardLaunch.markBackgroundInstall(build:"54", defaults:defaults, now:now)
        check(launch(build:"53") && launch(), "wrong build must show")
        DashboardLaunch.markBackgroundInstall(build:"54", defaults:defaults, now:now)
        check(launch(elapsed:600), "expired marker")
        defaults.removePersistentDomain(forName:key)
        func legacy(_ started: Double, _ verified: Double?) -> Bool {
            defaults.removePersistentDomain(forName: key)
            defaults.set(now.addingTimeInterval(started), forKey: "OVFLastScheduledUpdateCheck")
            defaults.set(verified.map { now.addingTimeInterval($0) }, forKey: "OVFLastSuccessfulUpdateCheck")
            return launch()
        }
        check(!legacy(-15, -14) && launch(), "0.7.0 scheduled update quiet on migration only")
        check(legacy(-120, -10), "manual update after an earlier automatic check")
        check(legacy(-15, nil) && legacy(-10, -40), "scheduled check was not successful")
        check(legacy(-500, -499) && legacy(20, 21), "old or future schedule")
        defaults.removePersistentDomain(forName: key)
        let early = DashboardPresenter()
        var opened = 0
        early.show()
        early.connect { opened += 1 }
        check(opened == 1, "early open should wait for SwiftUI")
        print("PASS login, manual, automatic, failed, expired and early requests")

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

        dashboard.show()
        let first = try await verify("launch")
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
