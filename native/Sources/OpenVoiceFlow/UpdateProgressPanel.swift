import AppKit
import SwiftUI

/// Nonmodal so the user can finish a recording. Closing this panel only
/// hides the receipt. The menu and dashboard can show it again.
@MainActor
final class UpdateProgressPanel {
    private var panel: NSPanel?
    var installNow: (() -> Void)?

    func show(_ progress: UpdateProgress) {
        if let panel {
            render(progress, in: panel)
            panel.orderFront(nil)
            return
        }
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 150),
                             styleMask: [.titled, .closable, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.title = "Updating OpenVoiceFlow"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.level = .floating
        render(progress, in: window)
        window.center()
        window.orderFront(nil)
        panel = window
    }

    func update(_ progress: UpdateProgress?) {
        guard let progress else {
            panel?.orderOut(nil)
            panel = nil
            return
        }
        if let panel { render(progress, in: panel) }
    }

    private func render(_ progress: UpdateProgress, in panel: NSPanel) {
        let view = NSHostingView(rootView: UpdateProgressView(progress: progress, installNow: installNow))
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
    }
}

private struct UpdateProgressView: View {
    let progress: UpdateProgress
    let installNow: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            if progress == .delayed {
                Image(systemName: "clock").font(.title).foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.regular).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                switch progress {
                case .waiting(let work):
                    Text("Update ready").font(.headline)
                    Text(work.detail + " OpenVoiceFlow will restart automatically when it’s done.")
                case .waitingUntilEvening:
                    Text("Update ready").font(.headline)
                    Text("OpenVoiceFlow will restart after 6 PM Pacific.")
                    Button("Install now") { installNow?() }
                case .restarting:
                    Text("Restarting OpenVoiceFlow…").font(.headline)
                    Text("The update will finish automatically.")
                case .delayed:
                    Text("Restart is taking longer than expected").font(.headline)
                    Text("After any recording finishes, quit OpenVoiceFlow from the menu bar and reopen it. If the version hasn’t changed, use the Mac installer.")
                    Link("Download the Mac installer", destination: URL(string: "https://openvoiceflow.com/download.html")!)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(width: 400, alignment: .leading)
    }
}
