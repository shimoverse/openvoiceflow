import SwiftUI

enum SpeechChoice: String, CaseIterable {
    case local = "On this Mac"
    case meta = "Meta Muse · Live"
    case router = "OpenRouter · After release"

    var symbolName: String {
        switch self {
        case .local: return "laptopcomputer"
        case .meta: return "waveform"
        case .router: return "cloud"
        }
    }
}

struct SpeechSettings: View {
    @ObservedObject var muse: MuseDictation
    @ObservedObject var router: RouterDictation
    @ObservedObject var tools: DictationTools
    let localModel: String
    let isPrivate: Bool
    @State private var pending: SpeechChoice?
    @State private var key = ""
    @State private var validation: Task<Void,Never>?

    private let providerHelp = "Switching providers disconnects the previous one."
    private let languageHelp = "Overrides the local language for dictation only. Try Tara to keep English words in Latin script."
    private let formattingHelp = "Formats lists, paragraphs, spoken email addresses, dates and numbers on this Mac."

    private var choice: SpeechChoice {
        if muse.consent != nil { return .meta }
        if router.consent != nil { return .router }
        return pending ?? .local
    }

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("Speech provider")
                Spacer()
                Picker("Speech provider", selection: Binding(get:{ choice },set:{ next in
                    guard choice != next else { return }
                    validation?.cancel()
                    key = ""
                    muse.disable()
                    router.disable()
                    pending = next
                })) {
                    ForEach(SpeechChoice.allCases, id: \.self) { provider in
                        Label(provider.rawValue, systemImage: provider.symbolName).tag(provider)
                    }
                }
                .pickerStyle(.menu).labelsHidden().frame(width: 298)
            }
            .help(providerHelp)
            .accessibilityHint(providerHelp)
            if isPrivate {
                Label("Private dictation is on. Only the local speech engine will run.", systemImage: "lock")
                    .foregroundStyle(.secondary)
            } else if choice == .local {
                Text("Cloud dictation starts only after you enable it with your own key.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if choice == .meta {
                MuseSettingsView(muse:muse)
            } else {
                Text("OpenRouter sends the entire recording to Meta Muse Voice Transcribe after release, including speech in password fields. Your API account may be charged. This is separate from text cleanup. Meetings and Retry stay local.")
                if router.consent == nil {
                    SecureField("OpenRouter speech key or leave blank for saved key",text:$key).textFieldStyle(.roundedBorder)
                    Text("Checks the key without audio, then saves it in Keychain. A cleanup key is never used automatically.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Check key and enable OpenRouter") {
                            let draft = key
                            key = ""
                            validation = Task { await router.enable(draft) }
                        }.disabled(router.checking)
                        Button("Remove saved speech key") { validation?.cancel(); router.disable(removeKey:true) }
                    }
                } else {
                    Button("Use this Mac only for transcription") { router.disable(); pending = nil }
                }
                if let message = router.message { Text(message).foregroundStyle(.secondary) }
                HStack {
                    Link("Get an OpenRouter key", destination:URL(string:"https://openrouter.ai/keys")!)
                    Link("Pricing",destination:URL(string:"https://openrouter.ai/meta/muse-voice-transcribe-1.0/")!)
                }
            }
            Divider()
            let allowsMixed = LocalModel.allowsMixed(localModel)
            Toggle(isOn: Binding(
                get: { allowsMixed && tools.mixed },
                set: { tools.mixed = $0 })) {
                    Text("English + Hindi on this Mac").frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(!allowsMixed)
                .help(languageHelp)
                .accessibilityHint(languageHelp)
            if !allowsMixed {
                Text("Choose Whisper Turbo, Qwen3-ASR or Tara to use both languages.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if tools.mixed {
                Text("Overrides your local dictation language.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Toggle(isOn: $tools.formatting) {
                Text("Smart formatting").frame(maxWidth: .infinity, alignment: .leading)
            }
                .help(formattingHelp)
                .accessibilityHint(formattingHelp)
        }.toggleStyle(.switch).tint(DT.moss).font(.system(size:13))
            .padding(.horizontal,16).padding(.vertical,12)
            .onDisappear { key = ""; validation?.cancel(); if router.checking { router.disable() } }
    }
}
