import SwiftUI

struct PendingResultsView: View {
    @ObservedObject var controller: AppController
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Dictation results").font(.title2.bold())
            Text("Finished dictation may be copied automatically when the setting is on or the editor cannot be verified for paste and the recovery shortcut is off. Copy here again whenever you need it. Results stay in memory until dismissed or quit; save anything you need before quitting. Other apps and clipboard managers may retain copied text.")
                .font(.caption).foregroundStyle(.secondary)
            if controller.lifecycle.pending.isEmpty {
                Text("No results waiting to copy.").foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(controller.lifecycle.pending) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.completed ? "Copied or paste dispatched" : "Waiting for Copy")
                                .font(.caption.bold()).foregroundStyle(.secondary)
                            Text(item.notice).font(.headline)
                            Text(item.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            HStack {
                                Button("Copy") { controller.copyPending(item) }
                                Button("Dismiss") { controller.dismissPending(item.id) }
                            }
                        }.padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }.padding(20).frame(minWidth: 480, idealWidth: 600, minHeight: 300, idealHeight: 500)
    }
}
