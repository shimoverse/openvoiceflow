import SwiftUI

/// The displayed target and every action close over the same immutable value.
/// If focus changes during a menu interaction, never re-read it in the action.
struct RewriteModeMenu: View {
    @ObservedObject var controller: AppController
    @ObservedObject var tracker: RewriteTargetTracker

    var body: some View {
        let target = tracker.selection
        Text(controller.settings.backend == .none ? "Raw transcript — rewriting off" :
                RewriteRouting.resolve(bundleID: target?.bundleID, settings: controller.settings).label)
        Menu(target?.title ?? "Rewrite mode — no target app identified") {
            if let target {
                Text(target.disclosure)
                ForEach(RewriteMode.allCases, id: \.self) { mode in
                    Button(mode.label) { controller.setRewriteMode(mode, for: target.bundleID) }
                }
            } else {
                Text("Activate the destination app first, or choose an app explicitly in Settings.")
            }
        }.disabled(controller.settings.backend == .none || target == nil)
    }
}
