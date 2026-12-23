import SwiftUI

struct ParakeetOfferView: View {
    let canSwitch: Bool
    let accept: () -> Void
    let decline: () -> Void
    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label { Text("Try NVIDIA Parakeet V3 for faster dictation") } icon: { LocalModelIcon(model: .parakeet) }
                .font(.title2.bold())
            Text("Parakeet was over 4× faster than Whisper Large v3 Turbo in our English test. Speed varies by Mac.")
            Text("Parakeet automatically detects 25 languages including English. Both models show live previews. Keep Whisper for 99 languages, Hindi or Hinglish.")
            DisclosureGroup("See all 25 languages and test details", isExpanded: $showDetails) {
                VStack(alignment: .leading, spacing: 10) {
                    Text((LocalModel.parakeet.codes ?? []).map(LocalModel.displayName).sorted().joined(separator: ", "))
                    Text("We tested 16 short synthetic English clips on an M4 Mac mini. With models loaded, median transcription time was 67 ms for Parakeet and 818 ms for Whisper Large v3 Turbo.")
                }
                .font(.callout).foregroundStyle(.secondary)
                .padding(.top, 4)
            }
            Label("About \(LocalModel.parakeet.size) to download. Whisper stays active until Parakeet is ready. Switch back anytime in Settings.", systemImage: "internaldrive")
                .font(.callout).foregroundStyle(.secondary)
            if !canSwitch {
                Text("Switching is unavailable right now. You can try later in Settings → Speech → Compare models.")
                    .font(.callout)
            }
            HStack {
                Spacer()
                Button("Keep Whisper", role: .cancel, action: decline)
                    .keyboardShortcut(.cancelAction)
                Button("Try Parakeet", action: accept)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSwitch)
                    .help("Download Parakeet (about \(LocalModel.parakeet.size)) and switch when it’s ready. You can cancel in Settings.")
            }
            .controlSize(.large)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 520)
    }
}

private extension DiscoveryItem {
    var title: String {
        switch self {
        case .history: return "Missed a paste? Find it in History"
        case .parakeet: return "Faster local dictation with Parakeet"
        case .compare: return "Compare local speech models"
        case .relaunch: return "Manual updates reopen the dashboard"
        case .paste: return "Paste your last dictation again"
        case .dictionary: return "Teach OpenVoiceFlow a name"
        case .performance: return "See how long dictation takes"
        }
    }

    var detail: String {
        switch self {
        case .history:
            return "Parakeet now shows words as you speak. Missed a paste? Copy the finished text from History, even after an update. Private dictations stay out of History."
        case .parakeet:
            return "New installs on compatible Apple silicon Macs start with NVIDIA Parakeet V3. It detects 25 languages and now shows live previews. For Hindi or Hinglish, choose Whisper. Updates keep your model."
        case .compare:
            return "Check download sizes and language support before switching. Try Tara for Hindi or Hinglish, or Qwen for multilingual speech on Apple silicon."
        case .relaunch:
            return "After accepting an update, OpenVoiceFlow restarts automatically when your active work finishes and brings the dashboard to the front. Automatic updates and login still happen in the background."
        case .paste:
            return "Missed the text field? Set a shortcut in Settings, click where you want the text and press the shortcut. ⌘V stays unchanged. Private dictations are excluded."
        case .dictionary:
            return "If the same name keeps coming out wrong, add its spelling in Personalize → Dictionary. You can also save a correction when editing a History entry."
        case .performance:
            return "See how much time speech recognition and cleanup take after you release the shortcut. Home shows this session’s results and excludes private dictations."
        }
    }

    var actionTitle: String? {
        switch self {
        case .history: return "Open History"
        case .parakeet, .compare: return "Compare models"
        case .relaunch: return nil
        case .paste: return "Choose a shortcut"
        case .dictionary: return "Open Dictionary"
        case .performance: return "View performance"
        }
    }
}

struct DiscoveryBell: View {
    @ObservedObject var discovery: DiscoveryState
    @Binding var presented: Bool
    let opened: () -> Void
    let expanded: (DiscoveryItem) -> Void
    let navigate: (DiscoveryItem) -> Void
    let markedAll: () -> Void
    @State private var selection: DiscoveryItem?

    var body: some View {
        let count = discovery.unreadCount
        Button {
            selection = nil
            presented.toggle()
            if presented { opened() }
        } label: {
            Image(systemName: count == 0 ? "bell" : "bell.fill")
                .font(.system(size: 15))
                .frame(width: 32, height: 30)
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text(count > 99 ? "99+" : "\(count)")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 15, minHeight: 15)
                            .background(Color(red: 0.72, green: 0.24, blue: 0.07), in: Capsule())
                            .offset(x: 2, y: -3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("What’s new and tips")
        .accessibilityValue("\(count) unread")
        .help(count == 0 ? "What’s new and tips" : "What’s new and tips · \(count) unread")
        .popover(isPresented: $presented, arrowEdge: .trailing) {
            VStack(spacing: 0) {
                HStack {
                    Text("What’s new").font(.headline)
                    Spacer()
                    Button("Mark all as read") {
                        discovery.markAllRead()
                        markedAll()
                    }
                    .buttonStyle(.link)
                    .disabled(discovery.unreadCount == 0)
                }
                .padding(16)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(DiscoveryItem.allCases.filter { $0.version != nil }) { item in row(item) }
                            Divider().padding(.vertical, 6)
                            Label("Tips", systemImage: "lightbulb").font(.headline).padding(.leading, 8)
                            ForEach(DiscoveryItem.allCases.filter { $0.version == nil }) { item in row(item) }
                        }
                        .padding(8)
                    }
                    .onChange(of: selection) { _, item in
                        // Keep the action visible when expanding the last row.
                        if let item { proxy.scrollTo(item.id) }
                    }
                }
            }
            .frame(width: 376, height: 414)
        }
    }

    private func row(_ item: DiscoveryItem) -> some View {
        let unread = discovery.isUnread(item)
        let isExpanded = selection == item
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                selection = isExpanded ? nil : item
                if !isExpanded {
                    discovery.markRead(item)
                    expanded(item)
                }
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(unread ? Color.accentColor : .clear)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 3) {
                        if let version = item.version {
                            Text("Version \(version)").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(item.title)
                            .fontWeight(unread ? .semibold : .regular)
                            .foregroundStyle(unread || isExpanded ? .primary : .secondary)
                    }
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : unread ? "Unread" : "Read")
            .help(isExpanded ? "Hide details" : "Show details and mark as read")
            if isExpanded {
                Text(item.detail)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 15)
                if let title = item.actionTitle {
                    Button(title) {
                        presented = false
                        navigate(item)
                    }
                    .buttonStyle(.link)
                    .padding(.leading, 15)
                }
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isExpanded ? Color.secondary.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 8))
    }
}
