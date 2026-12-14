import SwiftUI

struct MuseSettingsView: View {
    @ObservedObject var muse: MuseDictation
    @State private var draft = ""
    @State private var checkingTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Meta Muse Voice Transcribe").fontWeight(.medium)
                Spacer()
                Text(muse.consent == nil ? "Off · On this Mac" : "On · Meta cloud")
                    .foregroundStyle(.secondary)
            }
            Text("Optional. Streams microphone audio to Meta while you dictate, including in password fields. Meta charges your API account for processed audio. Avoid dictating secrets. Meetings, Retry and the fallback speech engine stay on this Mac.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Final text uses your existing AI cleanup and History settings. For the fastest paste, leave cleanup off.")
                .fixedSize(horizontal: false, vertical: true)
            if muse.consent != nil {
                Toggle("Prefer English and Hindi", isOn: $muse.bilingual)
                    .toggleStyle(.switch).tint(DT.moss)
                Text("Off lets Meta detect the language. Language hints apply to the next dictation.")
                    .foregroundStyle(.secondary).font(.caption)
                Button("Use this Mac only for transcription") { muse.disable() }
            } else {
                SecureField(muse.hasKey ? "New key or leave blank to use saved key" : "Meta Model API key",
                            text: $draft)
                    .accessibilityLabel("Meta Model API key")
                    .textFieldStyle(.roundedBorder)
                    .disabled(muse.checking)
                Text("Checking sends your key to Meta without audio. A successful check saves the key in Keychain and enables live dictation for future takes.")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
                HStack {
                    if muse.checking {
                        Button("Cancel check") { cancelCheck() }
                    } else {
                        Button("Check key and enable Meta") {
                            let key = draft
                            draft = ""
                            checkingTask = Task { await muse.enable(key) }
                        }
                        .disabled(!muse.hasKey && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if muse.hasKey && !muse.checking {
                        Button("Remove saved key") { draft = ""; muse.disable(removeKey: true) }
                    }
                }
            }
            if let message = muse.message {
                Text(message).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 16) {
                Link("Get a Meta key", destination: URL(string: "https://dev.meta.ai/")!)
                Link("Pricing", destination: URL(string: "https://dev.meta.ai/docs/pricing-rate-limits")!)
                Link("Data retention", destination: URL(string: "https://dev.meta.ai/help/policies-and-privacy/zero-data-retention")!)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16).padding(.vertical, 12)
        .onDisappear { draft = ""; cancelCheck() }
    }

    private func cancelCheck() {
        checkingTask?.cancel()
        checkingTask = nil
        if muse.checking { muse.disable() }
    }
}
