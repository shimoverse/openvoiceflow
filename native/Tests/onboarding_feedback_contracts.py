"""Source-bound native owner contracts; uses only synthetic draft/transcript data."""
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
ONBOARDING = ROOT / "Sources/OpenVoiceFlow/OnboardingView.swift"
FEEDBACK = ROOT / "Sources/OpenVoiceFlow/FeedbackView.swift"


def extract_block(source, marker):
    start = source.index(marker)
    brace = source.index("{", start)
    depth = 0
    for i in range(brace, len(source)):
        if source[i] == "{":
            depth += 1
        elif source[i] == "}":
            depth -= 1
            if depth == 0:
                return source[start:i + 1]
    raise AssertionError(f"Unclosed owner block: {marker}")


def run_swift(source):
    with tempfile.TemporaryDirectory(prefix="ovf-ui-contract-") as tmp:
        path = pathlib.Path(tmp) / "contract.swift"
        path.write_text(source)
        result = subprocess.run(["swift", str(path)], text=True, capture_output=True)
        if result.returncode:
            raise AssertionError(result.stdout + result.stderr)


class OnboardingPrivacyContracts(unittest.TestCase):
    def test_google_analytics_choice_lives_only_in_privacy_settings(self):
        onboarding = ONBOARDING.read_text()
        self.assertNotIn("Google Analytics", onboarding)
        self.assertNotIn("googleAnalyticsPreference", onboarding)
        dashboard = (ONBOARDING.parent / "DashboardView.swift").read_text()
        privacy = extract_block(dashboard, "private var privacySettings:")
        choice = extract_block(privacy, "if ProductUsageReporter.available && controller.settings.shareAnalytics")
        self.assertIn('Picker("Google Analytics"', choice)
        self.assertIn("controller.settings.googleAnalyticsPreference", choice)
        self.assertIn("controller.setGoogleAnalyticsPreference($0)", choice)


class OnboardingModelContracts(unittest.TestCase):
    def test_engine_symbols_render_and_comparison_uses_the_live_preview_capability(self):
        sources = ONBOARDING.parent
        guide = (sources / "ModelGuide.swift").read_text()
        icons = (sources / "LocalModelIcon.swift").read_text()
        models = (sources / "LocalModel.swift").read_text()
        tokens = (sources / "DesignTokens.swift").read_text()
        run_swift("\n".join([models, tokens, icons, guide, """
let whisper: [LocalModel] = [.tiny, .small, .medium, .large, .turbo]
precondition(Set(whisper.map { $0.symbolName }).count == 1)
let families: [LocalModel] = [.turbo, .parakeet, .qwen, .tara, .whistle]
precondition(Set(families.map { $0.symbolName }).count == families.count)
for model in LocalModel.allCases {
    precondition(NSImage(systemSymbolName: model.symbolName, accessibilityDescription: nil) != nil)
}
"""]))
        self.assertIn("LocalModelIcon(model:", ONBOARDING.read_text())
        self.assertIn("LocalModelIcon(model: option", guide)
        self.assertIn("selected.showsLivePreview", guide)
        self.assertLess(guide.index("!selected.supports(language) {"), guide.index("DisclosureGroup"))

    def test_settings_and_onboarding_tooltips_share_supported_languages_for_each_model(self):
        sources = ONBOARDING.parent
        onboarding = ONBOARDING.read_text()
        dashboard = (sources / "DashboardView.swift").read_text()
        guide = (sources / "ModelGuide.swift").read_text()
        catalog = dashboard.split("    static let languages:", 1)[1].split("    ]", 1)[0]
        run_swift("\n".join([
            (sources / "LocalModel.swift").read_text(),
            (sources / "WhistleEngine.swift").read_text(),
            "struct DashboardView {",
            "static let languages:" + catalog + "]",
            extract_block(dashboard, "static func supportedLanguages("),
            extract_block(dashboard, "static func languageOptions("),
            "}",
            extract_block(onboarding, "private struct EngineLanguageInfo"),
            r"""
for model in LocalModel.allCases {
    let list = DashboardView.supportedLanguages(for: model.id)
    let codes = Set(list.map(\.0))
    precondition(codes.count == list.count && Set(list.map(\.1)).count == list.count)
    precondition(list.allSatisfy { !$0.1.isEmpty && $0.0 != $0.1 })
    if let expected = model.codes {
        precondition(codes == Set(expected))
    } else {
        precondition(list.count == 99 && codes.contains("hi") && !codes.contains("yue"))
    }
    let info = EngineLanguageInfo.info(for: model.id)!
    precondition(info.tooltip.hasPrefix("\(model.name) · \(model.size)"))
    precondition(info.tooltip.contains(model.guidance))
    precondition(info.tooltip.contains("\(list.count) languages"))
    precondition(info.tooltip.hasSuffix(list.map(\.1).sorted().joined(separator: ", ")))
    precondition(info.matching("  ").count == list.count)
    precondition(info.matching(" hINdi ").map(\.0) == (model.supports("hi") ? ["hi"] : []))
    let mixed = info.matching("Hinglish").map(\.0).sorted()
    precondition(mixed == (LocalModel.allowsMixed(model.id) ? ["en", "hi"] : []))
    let options = DashboardView.languageOptions(list, including: "yue")
    precondition(options.count == list.count + (codes.contains("yue") ? 0 : 1))
    precondition(options.first { $0.0 == "yue" }?.1 ==
        (model == .qwen ? "Cantonese" : "Cantonese (unsupported)"))
}
precondition(DashboardView.supportedLanguages(for: "base.en").map(\.1) == ["English"])
precondition(EngineLanguageInfo.info(for: "base.en")?.languages.map(\.1) == ["English"])
precondition(EngineLanguageInfo.info(for: "unknown") == nil)
"""]))
        card = extract_block(onboarding, "private var engineCard:")
        self.assertIn("EngineLanguageInfo.info(for: engine.id)", card)
        self.assertIn(".help(info?.tooltip", card)
        self.assertIn("EngineLanguagesButton(name: engine.name, info: info,", card)
        self.assertIn("ModelLanguageGrid(languages: supported)", dashboard)
        self.assertIn("ModelLanguageGrid(languages: supportedLanguages(selected.id))", guide)

    def test_first_install_recommendation_and_live_preview(self):
        models = (ONBOARDING.parent / "LocalModel.swift").read_text()
        run_swift(models + """
func pick(_ free: Int64, arm: Bool = true, helper: Bool = true,
          language: String = "en", mixed: Bool = false) -> LocalModel {
    OnboardingModelPolicy.recommended(appleSilicon: arm, helperAvailable: helper,
                                      availableBytes: free, language: language, mixed: mixed)
}
let enough: Int64 = 6_000_000_000
precondition(pick(enough) == .parakeet)
precondition(pick(enough, arm: false) == .small)
precondition(pick(enough, helper: false) == .turbo)
precondition(pick(enough, mixed: true) == .turbo)
precondition(pick(enough - 1) == .turbo && pick(5_000_000_000) == .turbo)
precondition(pick(4_999_999_999) == .small && pick(0) == .small)
for language in LocalModel.parakeet.codes! {
    precondition(pick(enough, language: language) == .parakeet)
}
for language in ["", "hi", "en+hi", "ur", "zh", "auto"] {
    precondition(pick(enough, language: language) == .turbo)
}
for model in LocalModel.allCases {
    precondition(model.showsLivePreview == [.parakeet, .turbo, .large, .small, .medium, .tiny].contains(model))
}
""")

    def test_resumed_setup_explicit_download_retry_and_superseded_choice(self):
        source = ONBOARDING.read_text()
        models = (ONBOARDING.parent / "LocalModel.swift").read_text()
        phase = extract_block(source, "enum SetupPhase")
        step = source.split("private struct KnowMeDownloadStep:", 1)[1]
        actions = step[step.index("    private func appear()"):step.index("    /// Answers are written")]
        # Run the real picker actions with a controlled preparation and readiness boundary.
        run_swift(models + phase + '''
enum LocalSpeechError: Error { case failed }
enum Transcriber { typealias DownloadProgressObserver = @Sendable (Int64, Int64) -> Void }
@MainActor final class Controller {
    struct Settings { var whisperModel = "base.en"; var language = "en" }
    struct Tools { var mixed = false }
    struct Profile { var name = "" }
    struct Store { var profile = Profile() }
    var settings = Settings(), tools = Tools(), profileStore = Store()
    var modelSelectionGeneration = 0
    var downloads = 0, ready = false, interrupt = false
    func selectModel(_ id: String) async throws -> Int {
        try Task.checkCancellation()
        settings.whisperModel = id
        modelSelectionGeneration += 1
        return modelSelectionGeneration
    }
    func isModelReady(_ id: String, generation: Int) async -> Bool {
        ready && id == settings.whisperModel && generation == modelSelectionGeneration
    }
    func prepareOnboardingChoice(_ model: LocalModel,
        progress: Transcriber.DownloadProgressObserver) async throws -> Int {
        downloads += 1
        if interrupt { throw CancellationError() }
        progress(1, 1)
        return try await selectModel(model.id)
    }
    func prepareModelForOnboarding(_ id: String, generation: Int,
        progress: Transcriber.DownloadProgressObserver) async throws {
        downloads += 1
        progress(1, 1)
    }
}
@MainActor final class Meter {
    func update(received: Int64, expected: Int64) {}
    func beginOptimizing() {}
    func complete() {}
    func reset() {}
}
@MainActor final class Setup {
    let controller = Controller(), meter = Meter()
    struct Prefetch { var active = false }
    let parakeet = Prefetch()
    var phase = SetupPhase.checking, recommended = LocalModel.small
    var hydrated = false, showDetail = false, name = ""
    var selected: String?, failureDetail: String?
    var generation = 0, fraction = 0.0
    var pending: Task<Void, Never>?
''' + actions + '''
    func check() async {
        for saved in ["base.en", "legacy-model"] + LocalModel.allCases.map({ $0.id }) {
            controller.settings.whisperModel = saved
            appear()
            await pending?.value
            precondition(selected == saved && phase == .choose && controller.downloads == 0)
        }
        controller.ready = true
        appear()
        await pending?.value
        precondition(phase == .ready && controller.downloads == 0)
        choose(LocalModel.parakeet.id)
        precondition(phase == .choose && controller.downloads == 0)
        let old = controller.settings.whisperModel
        controller.interrupt = true
        phase = .preparing
        startDownload(LocalModel.parakeet.id)
        await pending?.value
        precondition(phase == .failed && failureDetail != nil && controller.settings.whisperModel == old)
        controller.interrupt = false
        phase = .preparing
        startDownload(LocalModel.parakeet.id)
        await pending?.value
        precondition(phase == .ready && controller.settings.whisperModel == LocalModel.parakeet.id)
        controller.ready = false
        choose(LocalModel.turbo.id)
        phase = .preparing
        startDownload(LocalModel.turbo.id)
        await pending?.value
        precondition(phase == .failed, "transfer without readiness must offer retry")
        phase = .preparing
        startDownload(LocalModel.small.id)
        let obsolete = pending
        choose(LocalModel.medium.id)
        await obsolete?.value
        precondition(selected == LocalModel.medium.id && phase == .choose)
        precondition(controller.settings.whisperModel == LocalModel.turbo.id)
    }
}
await Setup().check()
''')


class OnboardingPayoffContracts(unittest.TestCase):
    def test_skip_empty_and_recognition_have_consistent_visible_and_spoken_attribution(self):
        source = ONBOARDING.read_text()
        # Compile production's presentation owner, rather than duplicating its decisions.
        owner = extract_block(source, "struct FirstWordsPayoff")
        run_swift('''import Foundation
''' + owner + '''
func verify(_ recognized: String?, _ skipped: Bool, _ expectedTitle: String,
            _ expectedText: String, _ expectedAnnouncement: String) {
    let result = FirstWordsPayoff(recognizedText: recognized, skipped: skipped, comparison: nil)
    precondition(result.title == expectedTitle, "wrong visible attribution: \\(result.title)")
    precondition(result.text == expectedText, "wrong visible payoff: \\(result.text)")
    precondition(result.announcement == expectedAnnouncement, "wrong spoken attribution: \\(result.announcement)")
}
verify(nil, true, "READY WHEN YOU ARE", "Try your first dictation whenever you're ready.",
       "Try your first dictation whenever you're ready.")
verify("   ", false, "READY WHEN YOU ARE", "Try your first dictation whenever you're ready.",
       "Try your first dictation whenever you're ready.")
verify("The actual sentence.", false, "YOUR FIRST WORDS", "“The actual sentence.”",
       "Your first words: The actual sentence.")
verify("Stale result", true, "READY WHEN YOU ARE", "Try your first dictation whenever you're ready.",
       "Try your first dictation whenever you're ready.")
''')
        # The actual UI and announcement must consume the same owner, not a second fallback.
        payoff = source[source.index("private var payoffStep:"):source.index("/// Turns raw byte callbacks")]
        self.assertIn("Text(payoff.title)", payoff)
        self.assertIn("Text(payoff.text)", payoff)
        self.assertIn(".announcement: payoff.announcement", payoff)
        self.assertIn("skipped: skippedFirstTake", payoff)
        skip = extract_block(source, 'Button("Skip")')
        run_swift('''import Foundation
var skippedFirstTake = false
var helloDone = false
var step = 3
var fillTask: Task<Void, Never>?
func Button(_ label: String, action: () -> Void) { action() }
''' + skip + '''
precondition(skippedFirstTake && helloDone && step == 4, "Skip did not own attribution")
''')


class FeedbackHandoffContracts(unittest.TestCase):
    def test_missed_paste_requires_explicit_bug_submission_and_respects_diagnostic_choice(self):
        source = FEEDBACK.read_text()
        self.assertIn("@State private var pasteMissed = false", source)
        self.assertIn('Toggle("My dictation didn’t paste", isOn: $pasteMissed)', source)
        self.assertIn("pendingReport = nil", extract_block(source, ".onChange(of: pasteMissed)"))
        diagnostics = (FEEDBACK.parent / "DictationDiagnostics.swift").read_text()
        run_swift(diagnostics + '''
@MainActor final class Draft {
    enum Category { case bug, idea }
    enum Event { case feedbackSent }
    var controller: Draft { self }
    var usageCounters: Draft { self }
    var diagnostics: Draft { self }
    var category = Category.bug
    var contact = "", message = ""
    var pasteMissed = false, includeDiagnostics = true, privateMode = false
    var submitted = false, sendingReport = false, reportFailed = false
    var pendingReport: DiagnosticReport?
    var recent: [DiagnosticEvent] = []
    var attempts: [DiagnosticReport] = []
    var accepts = false, receipts = 0
    func record(_ event: Event) { receipts += 1 }
    func submit(_ report: DiagnosticReport) async -> Bool {
        attempts.append(report)
        return accepts
    }
''' + "\n".join(extract_block(source, marker) for marker in (
            "private var reportLengthValid:", "private var canSend:", "private func submitProblem()")) + '''
    func sendAndWait() async {
        submitProblem()
        for _ in 0..<100 where sendingReport { await Task.yield() }
        precondition(!sendingReport)
    }
    func check() async {
        precondition(!canSend)
        pasteMissed = true
        precondition(canSend && attempts.isEmpty)
        category = .idea
        precondition(!canSend)
        category = .bug
        message = String(repeating: "x", count: 8001)
        precondition(!canSend)
        message = ""
        recent = [.init(stage: .paste, reason: .dispatched, destination: "chrome", model: "base",
            backend: "none", engine: "local", durationMs: 250, autoPaste: true,
            cursorPaste: true, clipboardCopy: false)]
        includeDiagnostics = false
        await sendAndWait()
        precondition(reportFailed && receipts == 0 && attempts.count == 1)
        let first = attempts[0]
        precondition(first.kind == .manual && first.pasteMissed == true && first.events.isEmpty)
        precondition(first.message == nil && first.email == nil)
        accepts = true
        await sendAndWait()
        precondition(submitted && receipts == 1 && attempts == [first, first] && !canSend)

        for isPrivate in [false, true] {
            let draft = Draft()
            draft.privateMode = isPrivate
            draft.recent = recent
            draft.pasteMissed = true
            await draft.sendAndWait()
            precondition(draft.attempts.first?.events == (isPrivate ? [] : recent))
        }
    }
}
await Draft().check()
''')

    def test_failed_handoff_retains_draft_and_receipt_only_on_acceptance(self):
        source = FEEDBACK.read_text()
        send = extract_block(source, "private func send()")
        # The only substituted boundary is the OS handoff. The owner method runs unchanged.
        send = send.replace("NSWorkspace.shared.open(url)", "open(url)").replace("openMail(url)", "open(url)")
        run_swift('''import Foundation
struct UsageSnapshot { init(controller: Controller) {} }
final class Counters {
    enum Event { case feedbackSent }
    var sent = 0
    func record(_ event: Event) { sent += 1 }
}
final class Controller { let usageCounters = Counters() }
final class Draft {
    enum Category: String { case idea = "Feature idea" }
    static func emailBody(category: String, message: String, contact: String?,
                          snapshot: UsageSnapshot) -> String { message + (contact ?? "") }
    let controller = Controller()
    var category: Category = .idea
    var message = "A synthetic report"
    var contact = "synthetic@example.test"
    var handoffFailed = false
    var dismissals = 0
    var accepts = false
    var openedURL: URL?
    func onDismiss() { dismissals += 1 }
    func open(_ url: URL) -> Bool { openedURL = url; return accepts }
''' + send + '''
    func check() {
        send()
        precondition(handoffFailed, "failed handoff needs visible recovery")
        precondition(dismissals == 0, "failed handoff discarded draft")
        precondition(controller.usageCounters.sent == 0, "failed handoff recorded receipt")
        precondition(message == "A synthetic report" && contact == "synthetic@example.test")
        precondition(openedURL?.scheme == "mailto")
        accepts = true
        send()
        precondition(!handoffFailed)
        precondition(dismissals == 1 && controller.usageCounters.sent == 1)
    }
}
Draft().check()
''')

    def test_outside_click_cannot_discard_failed_handoff(self):
        source = FEEDBACK.read_text()
        # The custom sheet's parent click must obey the form's failure state.
        callback = extract_block(source, "SheetOutsideClickDismissal(onOutsideClick:")
        callback = callback[callback.index("{"):]
        run_swift('''import Foundation
var handoffFailed = true
var sendingReport = false
var reportFailed = false
var dismissals = 0
func onDismiss() { dismissals += 1 }
let outsideClick: () -> Void = ''' + callback + '''
outsideClick()
precondition(dismissals == 0, "outside click discarded unsent feedback")
handoffFailed = false
outsideClick()
precondition(dismissals == 1, "outside click no longer dismisses ordinary sheets")
''')
        self.assertIn('Text("Couldn’t open your email app. Your draft is still here; try again or copy it.")', source)


if __name__ == "__main__":
    unittest.main()
