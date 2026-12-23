import Foundation

@main struct DiagnosticTests {
    @MainActor static func main() async throws {
        let name = "ovf-diagnostics-contract-\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var sent: [DiagnosticReport] = []
        let reporter = DictationDiagnostics(defaults: defaults, networkAllowed: true) { report in
            sent.append(report)
            return true
        }
        func event(_ reason: DiagnosticReason, stage: DiagnosticStage = .paste, ms: Int = 20) -> DiagnosticEvent {
            .init(stage: stage, reason: reason, destination: DiagnosticEvent.destination("com.openai.codex"),
                  model: DiagnosticEvent.model("base.en"), backend: "none", engine: "local", durationMs: ms,
                  autoPaste: true, cursorPaste: true, clipboardCopy: false)
        }
        func settle() async { for _ in 0..<100 { await Task.yield() } }
        reporter.start(defaultEnabled: true, privateMode: false)
        precondition(reporter.enabled)
        let attempt = UUID()
        reporter.record(event(.ok, stage: .capture), operation: attempt)
        reporter.record(event(.ok, stage: .transcription), operation: attempt)
        reporter.record(event(.ok, stage: .history), operation: attempt)
        reporter.record(event(.pasteEventFailed), operation: attempt)
        await settle()
        precondition(sent.count == 1 && sent[0].kind == .automatic && sent[0].events.count == 4)
        precondition(sent[0].events.last!.reason == .pasteEventFailed)
        reporter.record(event(.pasteEventFailed, ms: 21), operation: UUID())
        await settle()
        precondition(sent.count == 1, "one repeated failure signature within a minute should not flood the server")
        func payload(_ report: DiagnosticReport) throws -> [String: Any] {
            let encoded = try JSONEncoder().encode(report)
            return try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        }
        let data = try payload(sent[0])
        precondition(data["message"] == nil && data["email"] == nil)
        precondition(data["deviceId"] == nil && data["operation"] == nil)
        precondition(data["pasteMissed"] == nil)
        let automatic = try payload(.init(kind: .automatic, events: [event(.pasteUnconfirmed)], pasteMissed: true))
        precondition(automatic["pasteMissed"] == nil, "automatic errors cannot assert a user-reported miss")
        let unmarked = try payload(.init(kind: .manual, events: [event(.pasteUnconfirmed)],
                                         message: "My dictation didn’t paste"))
        precondition(unmarked["pasteMissed"] == nil, "neither a technical event nor a message checks the box")
        let marked = try payload(.init(kind: .manual, events: [], pasteMissed: true))
        precondition(marked["pasteMissed"] as? Bool == true && (marked["events"] as? [Any])?.isEmpty == true)
        precondition(marked["message"] == nil && marked["email"] == nil)
        precondition(DiagnosticEvent.destination("private.customer.app") == "other")
        precondition(DiagnosticEvent.model("secret-custom-model") == "other")

        reporter.setEnabled(false)
        let disabledAttempt = UUID()
        reporter.record(event(.targetChanged), operation: disabledAttempt)
        await settle()
        precondition(sent.count == 1 && !reporter.recent.isEmpty)
        let manual = DiagnosticReport(kind: .manual, events: reporter.recent, message: "Synthetic problem", email: nil)
        let accepted = await reporter.submit(manual)
        precondition(accepted && sent.count == 2 && sent.last?.kind == .manual)
        reporter.setEnabled(true)
        reporter.record(event(.pasteEventFailed), operation: disabledAttempt)
        await settle()
        precondition(sent.count == 3 && sent.last?.events.count == 1,
                     "automatic reporting must not backfill stages from an opted-out period")
        reporter.setPrivateMode(true)
        reporter.record(event(.clipboardWriteFailed), operation: UUID())
        await settle()
        precondition(reporter.recent.isEmpty && sent.count == 3)
        reporter.setPrivateMode(false)
        reporter.record(event(.clipboardWriteFailed), operation: UUID())
        await settle()
        precondition(sent.count == 4)
        let slow = UUID(), next = UUID()
        reporter.record(event(.ok, stage: .transcription), operation: slow)
        reporter.record(event(.ok, stage: .capture), operation: next)
        reporter.record(event(.pasteUnconfirmed), operation: slow)
        reporter.record(event(.emptyTranscription, stage: .transcription), operation: next)
        reporter.record(event(.dispatched), operation: UUID())
        await settle()
        precondition(sent.count == 6 && sent[4].events.map(\.stage) == [.transcription, .paste] &&
                     sent[4].events.last?.reason == .pasteUnconfirmed &&
                     sent[5].events.map(\.stage) == [.capture, .transcription],
                     "late paste reports must preserve both takes without mixing their traces")
        reporter.setEnabled(false)

        let restarted = DictationDiagnostics(defaults: defaults, networkAllowed: true) { _ in fatalError("opt-out sent a report") }
        restarted.start(defaultEnabled: true, privateMode: false)
        precondition(!restarted.enabled)
        restarted.record(event(.targetChanged), operation: UUID())
        await settle()

        var rejected: [DiagnosticReason] = []
        let retry = DictationDiagnostics(defaults: defaults, networkAllowed: true) { report in
            rejected.append(report.events.last!.reason)
            if report.events.last!.reason == .pasteUnavailable { throw DiagnosticTransportError.rejected }
            return true
        }
        retry.start(defaultEnabled: true, privateMode: false)
        retry.setEnabled(true)
        retry.record(event(.pasteUnavailable), operation: UUID())
        retry.record(event(.targetChanged), operation: UUID())
        await settle()
        precondition(rejected == [.pasteUnavailable, .targetChanged], "permanent failure must not block later reports")
        retry.setEnabled(false)

        let offline = DictationDiagnostics(defaults: defaults, networkAllowed: true) { _ in false }
        offline.start(defaultEnabled: true, privateMode: false)
        offline.setEnabled(true)
        offline.record(event(.pasteUnavailable), operation: UUID())
        await settle()
        precondition(defaults.data(forKey: "pendingDictationDiagnosticReports") != nil)
        offline.setEnabled(false)
        precondition(defaults.data(forKey: "pendingDictationDiagnosticReports") == nil)
        print("PASS: technical trace, automatic failure only, deduplication, manual consent, opt-out, private mode, bounded retry and clearing")
    }
}
