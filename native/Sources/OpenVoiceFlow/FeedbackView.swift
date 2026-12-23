import AppKit
import SwiftUI

/// Bug reports go directly to the private support service. Other feedback
/// continues through the user's email app. A missed paste is reported only
/// when the user checks the box and sends the form.
struct FeedbackView: View {
    @ObservedObject var controller: AppController
    let onDismiss: () -> Void
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var diagnostics = DictationDiagnostics.shared

    init(controller: AppController, onDismiss: @escaping () -> Void, reportProblem: Bool = false) {
        self.controller = controller
        self.onDismiss = onDismiss
        _category = State(initialValue: reportProblem ? .bug : .idea)
    }

    enum Category: String, CaseIterable, Identifiable {
        case bug = "Something's broken"
        case idea = "Feature idea"
        case praise = "Just saying thanks"
        case other = "Something else"
        var id: String { rawValue }

        /// Short enough that all four segments fit a 480pt-wide sheet without
        /// truncating — the full rawValue is still what goes in the email
        /// subject/body, this is only what the segmented control displays.
        var shortLabel: String {
            switch self {
            case .bug: return "Bug"
            case .idea: return "Idea"
            case .praise: return "Thanks"
            case .other: return "Other"
            }
        }
    }

    @State private var category: Category = .idea
    @State private var message = ""
    @State private var contact = ""
    @State private var handoffFailed = false
    @State private var pasteMissed = false
    @State private var includeDiagnostics = true
    @State private var sendingReport = false
    @State private var submitted = false
    @State private var reportFailed = false
    @State private var pendingReport: DiagnosticReport?

    private var dark: Bool { scheme == .dark }
    private var ink: Color { dark ? DT.inkDark : DT.inkLight }
    private var ink2: Color { dark ? DT.ink2Dark : DT.ink2Light }
    private var fill: Color { dark ? .white.opacity(0.06) : .black.opacity(0.05) }

    private var reportLengthValid: Bool {
        message.utf8.count <= 8000 && contact.utf8.count <= 254 &&
            !message.contains("\0") && !contact.contains("\0")
    }

    private var canSend: Bool {
        guard !sendingReport, !submitted else { return false }
        let hasMessage = !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard category == .bug else { return hasMessage }
        return reportLengthValid && (hasMessage || pasteMissed ||
            (includeDiagnostics && !controller.privateMode && !diagnostics.recent.isEmpty))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: category == .bug ? 12 : 16) {
            HStack {
                Text(category == .bug ? "Report a problem" : "Send feedback").font(.system(size: 20, weight: .bold)).foregroundStyle(ink)
                Spacer()
                Button(submitted ? "Done" : "Cancel") { onDismiss() }.buttonStyle(.plain).foregroundStyle(ink2)
                    .disabled(sendingReport)
            }

            Picker("", selection: $category) {
                ForEach(Category.allCases) { Text($0.shortLabel).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).disabled(sendingReport || submitted)

            if category == .bug {
                Toggle("My dictation didn’t paste", isOn: $pasteMissed)
                    .toggleStyle(.checkbox)
                    .disabled(sendingReport || submitted)
            }

            TextEditor(text: $message)
                .font(.system(size: 13))
                .disabled(sendingReport || submitted)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 130)
                .background(RoundedRectangle(cornerRadius: 8).fill(fill))
                .overlay(alignment: .topLeading) {
                    if message.isEmpty {
                        Text(category == .bug && pasteMissed
                             ? "Which app or browser were you using? (optional)"
                             : "What happened, or what would help?")
                            .font(.system(size: 13)).foregroundStyle(ink2)
                            .padding(.horizontal, 12).padding(.vertical, 14)
                            .allowsHitTesting(false)
                    }
                }

            TextField("Email (optional)", text: $contact)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .disabled(sendingReport || submitted)

            if category == .bug && !submitted {
                Toggle("Include recent technical diagnostics", isOn: $includeDiagnostics)
                    .disabled(controller.privateMode || diagnostics.recent.isEmpty || sendingReport)
                Text(controller.privateMode ? "Private dictation has no diagnostic history." :
                    "Includes app and macOS versions, error categories, timings, settings and supported app names. No audio, transcripts or clipboard contents.")
                    .font(.caption).foregroundStyle(ink2)
                if !reportLengthValid {
                    Text("Please shorten the description or email address.").font(.caption).foregroundStyle(DT.errorAccent)
                }
                if reportFailed {
                    HStack {
                        Text("Couldn’t send your report. Your draft is still here. Try again.")
                            .font(.caption).foregroundStyle(DT.errorAccent)
                        if !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("Copy message") { _ = Paster.copy(message) }.buttonStyle(.plain)
                        }
                    }
                }
            }
            if submitted {
                Text("Report received. Thank you for helping improve OpenVoiceFlow.")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(ink)
            }

            if handoffFailed {
                Text("Couldn’t open your email app. Your draft is still here; try again or copy it.")
                    .font(.system(size: 12)).foregroundStyle(DT.errorAccent)
                Button("Copy message") {
                    _ = Paster.copy(message)
                }
                    .buttonStyle(.plain).foregroundStyle(ink)
            }

            Spacer(minLength: 0)

            HStack {
                Spacer()
                if submitted {
                    Button("Done") { onDismiss() }.buttonStyle(.borderedProminent).tint(DT.emberWave)
                } else {
                    if sendingReport { ProgressView().controlSize(.small) }
                    Button(sendingReport ? "Sending…" : "Send") {
                        if category == .bug { submitProblem() } else { send() }
                    }
                    .buttonStyle(.borderedProminent).tint(DT.emberWave)
                    .disabled(!canSend)
                }
            }
        }
        .padding(24)
        .frame(width: 480, height: category == .bug ? 480 : 380)
        .onChange(of: message) { _, _ in pendingReport = nil; reportFailed = false }
        .onChange(of: contact) { _, _ in pendingReport = nil; reportFailed = false }
        .onChange(of: pasteMissed) { _, _ in pendingReport = nil; reportFailed = false }
        .onChange(of: includeDiagnostics) { _, _ in pendingReport = nil; reportFailed = false }
        .onChange(of: category) { _, _ in pendingReport = nil; reportFailed = false }
        .onChange(of: controller.privateMode) { _, _ in pendingReport = nil }
        .interactiveDismissDisabled(sendingReport || reportFailed)
        .background(SheetOutsideClickDismissal(onOutsideClick: {
            if !handoffFailed && !sendingReport && !reportFailed { onDismiss() }
        }))
    }

    private func submitProblem() {
        guard category == .bug, canSend else { return }
        let cleanMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let reply = contact.trimmingCharacters(in: .whitespacesAndNewlines)
        let events = includeDiagnostics && !controller.privateMode ? diagnostics.recent : []
        let report = pendingReport ?? DiagnosticReport(kind: .manual, events: events,
            message: cleanMessage.isEmpty ? nil : cleanMessage, email: reply.isEmpty ? nil : reply,
            pasteMissed: pasteMissed)
        pendingReport = report
        sendingReport = true
        reportFailed = false
        Task {
            let accepted = await diagnostics.submit(report)
            sendingReport = false
            if accepted {
                controller.usageCounters.record(.feedbackSent)
                submitted = true
            } else { reportFailed = true }
        }
    }

    private func send() {
        let body = Self.emailBody(
            category: category.rawValue,
            message: message.trimmingCharacters(in: .whitespacesAndNewlines),
            contact: contact.trimmingCharacters(in: .whitespacesAndNewlines),
            snapshot: UsageSnapshot(controller: controller)
        )
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = "contact@openvoiceflow.com"
        components.queryItems = [
            URLQueryItem(name: "subject", value: "OpenVoiceFlow feedback: \(category.rawValue)"),
            URLQueryItem(name: "body", value: body),
        ]
        guard let url = components.url, NSWorkspace.shared.open(url) else {
            handoffFailed = true
            return
        }
        handoffFailed = false
        controller.usageCounters.record(.feedbackSent)
        onDismiss()
    }

    static func emailBody(category: String, message: String, contact: String?, snapshot: UsageSnapshot) -> String {
        var lines = [message, "", "—"]
        if let contact, !contact.isEmpty {
            lines.append("Reply to: \(contact)")
        }
        lines.append(contentsOf: [
            "",
            "Usage snapshot (aggregate counts only — no dictated text):",
            "  App version: \(snapshot.appVersion)",
            "  Using since: \(snapshot.usingSince)",
            "  Total words dictated: \(snapshot.totalWords)",
            "  Total time back: \(snapshot.timeBack)",
            "  Current streak: \(snapshot.streakDays) day(s)",
            "  Last 7 days (minutes returned): \(snapshot.lastWeekMinutes.map(String.init).joined(separator: ", "))",
            "  Total takes recorded: \(snapshot.totalTakes)",
        ])
        return lines.joined(separator: "\n")
    }
}

/// A small, aggregate slice of on-device usage stats — the same figures
/// already shown on the Home pane — bundled into a feedback submission.
/// No dictation text, snippets, dictionary, or profile data.
struct UsageSnapshot {
    let appVersion: String
    let usingSince: String
    let totalWords: Int
    let timeBack: String
    let streakDays: Int
    let lastWeekMinutes: [Int]
    let totalTakes: Int

    @MainActor
    init(controller: AppController) {
        let history = controller.historyStore
        appVersion = "v\(UpdaterController.shared.appVersion)"
        if let since = controller.settings.firstUseDate {
            let f = DateFormatter()
            f.dateFormat = "MMMM yyyy"
            usingSince = f.string(from: since)
        } else {
            usingSince = "unknown"
        }
        totalWords = history.totalWords
        let minutes = history.totalMinutes
        timeBack = minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
        streakDays = history.streak
        lastWeekMinutes = history.minutesLastWeek
        totalTakes = history.entries.count
    }
}
