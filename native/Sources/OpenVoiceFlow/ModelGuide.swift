import SwiftUI

/// Let people compare models and languages before committing to a download.
struct ModelGuide: View {
    @Environment(\.dismiss) private var dismiss
    let active: String
    let language: String
    let supportedLanguages: (String) -> [(String, String)]
    @State var selected: LocalModel
    let activate: (LocalModel) -> Void

    // The preview and language rows already cover these capabilities.
    private var recommendation: String {
        switch selected {
        case .parakeet: return "Recommended for fast dictation in English. Choose Whisper for Hindi or Hinglish."
        case .turbo: return "A good choice for switching languages, including Hindi and Hinglish."
        default: return selected.guidance
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Compare speech engines").font(.title2.bold())
                Spacer()
                Label("On this Mac", systemImage: "laptopcomputer")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 16) {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(LocalModel.allCases) { option in
                            modelRow(option)
                        }
                    }
                }.frame(width: 252)
                Divider()
                ScrollView {
                    modelDetails
                }
                // Start each comparison at its summary with the language list folded.
                .id(selected)
            }.frame(height: 418)
            Divider()
            HStack {
                Text(selected.id == active ? "Current model" : selected == .whistle ? selected.size : "About \(selected.size) if needed")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(selected.id == active ? "Check model" : "Use model") {
                    activate(selected)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
                    .disabled(!selected.available || !selected.supports(language))
            }
        }
        .padding(22).frame(width: 656)
    }

    private func modelRow(_ option: LocalModel) -> some View {
        Button {
            selected = option
        } label: {
            HStack(spacing: 8) {
                LocalModelIcon(model: option)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.name).fontWeight(.medium)
                    Text(option.size).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if option.id == active {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        .accessibilityLabel("Current model")
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(Color.accentColor.opacity(option == selected ? 0.14 : 0),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(option.guidance + " " + option.languages)
        .accessibilityAddTraits(option == selected ? .isSelected : [])
    }

    private var modelDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                LocalModelIcon(model: selected, size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(selected.name).font(.headline)
                    Text(selected.showsLivePreview ? "Supports live previews" : "Text appears after release")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Text(recommendation).fixedSize(horizontal: false, vertical: true)
            if selected.usesMLX && selected.available {
                Label("Apple silicon", systemImage: "cpu")
                    .font(.callout).foregroundStyle(.secondary)
                Label("One download from Hugging Face. No API key needed.", systemImage: "arrow.down.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !selected.available {
                Label("Requires an Apple silicon Mac and the complete app download.", systemImage: "exclamationmark.triangle")
            } else if !selected.supports(language) {
                Label("Your language is \(LocalModel.displayName(language)). Choose a supported language in Settings first.",
                      systemImage: "exclamationmark.triangle")
            }
            Divider()
            DisclosureGroup {
                ModelLanguageGrid(languages: supportedLanguages(selected.id))
                    .padding(.top, 8)
            } label: {
                Text(selected.languages).fontWeight(.medium)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, 8).padding(.vertical, 5)
    }
}

/// Keep the list alphabetical even when the picker puts English first.
struct ModelLanguageGrid: View {
    let languages: [(String, String)]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)],
                  alignment: .leading, spacing: 6) {
            ForEach(languages.sorted { $0.1 < $1.1 }, id: \.0) { language in
                Text(language.1)
            }
        }
        .font(.callout).textSelection(.enabled)
    }
}
