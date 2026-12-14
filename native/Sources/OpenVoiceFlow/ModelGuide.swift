import SwiftUI

/// Let people compare models and languages before committing to a download.
struct ModelGuide: View {
    @Environment(\.dismiss) private var dismiss
    let active: String
    let language: String
    let whisperLanguages: [(String, String)]
    @State var selected: LocalModel
    let activate: (LocalModel) -> Void

    private var names: [String] {
        selected.codes?.map(LocalModel.displayName).sorted() ?? whisperLanguages.map(\.1).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Compare local speech models").font(.title2.bold())
            Text("Compare languages before downloading. Models run on your Mac after setup.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 2) {
                    ForEach(LocalModel.allCases) { option in
                        Button {
                            selected = option
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(option.name).fontWeight(.medium)
                                    Text(option.size).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if option.id == active {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                        .accessibilityLabel("Current model")
                                }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.accentColor.opacity(option == selected ? 0.16 : 0)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(option.guidance + " " + option.languages)
                        .accessibilityAddTraits(option == selected ? .isSelected : [])
                    }
                }.frame(width: 218)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(selected.name).font(.headline)
                        Text(selected.guidance).fixedSize(horizontal: false, vertical: true)
                        if selected.usesMLX {
                            Label("Apple silicon · Text appears after release", systemImage: "cpu")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Divider()
                        Text(selected.languages).fontWeight(.semibold)
                        Text(names.joined(separator: ", ")).lineSpacing(3).textSelection(.enabled)
                        if selected.usesMLX {
                            Text("Downloads model files from Hugging Face once. No API key needed.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        if !selected.available {
                            Text("Requires an Apple silicon Mac and the complete app download.").foregroundStyle(.secondary)
                        } else if !selected.supports(language) {
                            Text("Your language is \(LocalModel.displayName(language)). Choose a supported language in Settings first.")
                                .foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8)
                }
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
}
