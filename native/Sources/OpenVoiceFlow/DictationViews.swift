import SwiftUI

struct HistoryEditor: View {
    @Environment(\.dismiss) private var dismiss
    let entry: HistoryEntry
    let save: (String, Correction?) -> Bool
    @State private var draft: String
    @State private var approval: Correction?
    @State private var failed = false

    init(entry: HistoryEntry, save: @escaping (String, Correction?) -> Bool) {
        self.entry = entry
        self.save = save
        _draft = State(initialValue: entry.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Edit dictation").font(.title2.bold())
            Text("Changes apply to History on this Mac. Previously pasted text stays as it was.")
                .font(.callout).foregroundStyle(.secondary)
            TextEditor(text: $draft).font(.body).padding(8).frame(height: 170)
                .overlay(RoundedRectangle(cornerRadius:8).stroke(.quaternary))
            if let suggestion = Correction.suggestion(from: entry.text, to: draft) {
                Toggle("Remember “\(suggestion.heard)” → “\(suggestion.replacement)”", isOn: Binding(
                    get: { approval == suggestion }, set: { approval = $0 ? suggestion : nil }))
                Text("Apply this spelling locally to future dictations, even with cleanup off. Remove it in Personalize → Dictionary.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if failed { Text("Couldn’t save all changes. Check local storage before trying again.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    let match = Correction.suggestion(from: entry.text, to: draft)
                    if save(draft, approval == match ? match : nil) { dismiss() } else { failed = true }
                }.keyboardShortcut(.defaultAction)
                    .disabled(draft == entry.text || draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(22).frame(width:490)
    }
}

struct CorrectionSettings: View {
    @ObservedObject var tools: DictationTools
    @State private var heard = ""
    @State private var preferred = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Local corrections").font(.headline)
            Text("Save a correction here or when editing History. These rules apply on this Mac even with AI cleanup off.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField("Heard as", text: $heard)
                Image(systemName: "arrow.right")
                TextField("Write as", text: $preferred)
                Button("Save") {
                    if tools.learn(Correction(heard: heard, replacement: preferred)) { heard = ""; preferred = "" }
                }.disabled(heard.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ||
                           preferred.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || heard == preferred)
            }
            if tools.storageFailed { Text("Corrections couldn’t be saved. Existing files were kept.").foregroundStyle(.red) }
            ForEach(tools.rules) { rule in
                HStack {
                    Text("\(rule.heard) → \(rule.replacement)")
                    Spacer()
                    Button("Remove") { tools.remove(rule) }.buttonStyle(.borderless)
                }
            }
            Divider()
            Text("AI cleanup dictionary").font(.headline)
        }
    }
}

struct PerformanceCard: View {
    @ObservedObject var tools: DictationTools
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("Dictation performance").font(.headline)
                Spacer()
                Text("This session").font(.caption).foregroundStyle(.secondary)
            }
            if let last = tools.metrics.last {
                let waits = tools.metrics.map(\.waitMS).sorted()
                let cost = tools.metrics.reduce(0.0) { $0 + $1.cost }
                HStack(spacing:22) {
                    stat("Last result", "\(last.waitMS) ms")
                    stat("Median wait", "\(waits[waits.count / 2]) ms")
                    stat("Last pace", "\(last.wpm) wpm")
                    stat("Est. speech cost", String(format:"$%.4f",cost))
                }
                Text("\(last.provider)  ·  Speech \(last.speechMS) ms  ·  Cleanup \(max(0,last.waitMS-last.speechMS)) ms")
                    .font(.callout)
                Text("Release to text ready, before paste. Last \(waits.count) results. Speech estimates use $0.18/hour for successful Muse requests. Cleanup, retries and failed requests may have separate charges.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Dictate to see how long speech recognition and cleanup take. Private dictations are excluded.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.padding(18).frame(maxWidth:.infinity,alignment:.leading)
            .background(.quaternary,in:RoundedRectangle(cornerRadius:14))
    }
    private func stat(_ title:String, _ value:String) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}