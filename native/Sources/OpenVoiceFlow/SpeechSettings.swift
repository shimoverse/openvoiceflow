import SwiftUI

enum SpeechChoice: String, CaseIterable {
    case local = "On this Mac"
    case meta = "Meta Muse · Live"
    case router = "OpenRouter · After release"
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

    private var choice: SpeechChoice {
        if muse.consent != nil { return .meta }
        if router.consent != nil { return .router }
        return pending ?? .local
    }

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Picker("Speech provider",selection: Binding(get:{ choice },set:{ next in
                guard choice != next else { return }
                validation?.cancel()
                key = ""
                muse.disable()
                router.disable()
                pending = next
            })) {
                ForEach(SpeechChoice.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu)
            if isPrivate {
                Text("Private dictation is on. Only the local speech engine will run.").foregroundStyle(.secondary)
            } else if choice == .local {
                Text("Local by default. Changing providers switches off the previous connection. Cloud dictation starts only after you enable it with your own key.")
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
            Toggle("English + Hindi on this Mac",isOn: Binding(
                get: { LocalModel.allowsMixed(localModel) && tools.mixed },
                set: { tools.mixed = $0 }))
                .disabled(!LocalModel.allowsMixed(localModel))
            Text(!LocalModel.allowsMixed(localModel) ?
                 "Choose Whisper Turbo, Qwen3-ASR or Tara to use both languages." :
                 "Overrides the local language for dictation only. Try Tara to keep English words in Latin script.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Smart formatting",isOn:$tools.formatting)
            Text("Format ordered lists, long paragraphs, spoken email addresses, dates and digit sequences locally. Off by default.")
                .font(.caption).foregroundStyle(.secondary)
        }.toggleStyle(.switch).tint(DT.moss).font(.system(size:13))
            .padding(.horizontal,16).padding(.vertical,12)
            .onDisappear { key = ""; validation?.cancel(); if router.checking { router.disable() } }
    }
}