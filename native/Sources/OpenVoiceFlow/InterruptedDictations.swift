import SwiftUI

/// Interrupted raw speech stays in this session unless explicitly copied.
struct InterruptedDictations: View {
    @ObservedObject var controller: AppController

    var body: some View {
        let interrupted = controller.lifecycle.interrupted
        if !interrupted.isEmpty {
            DisclosureGroup("Interrupted dictations · this session only") {
                ForEach(interrupted) { item in
                    HStack {
                        Text(item.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        Button("Copy") { controller.copyPending(item) }
                        Button("Remove") { controller.dismissPending(item.id) }
                    }
                }
            }
        }
    }
}
