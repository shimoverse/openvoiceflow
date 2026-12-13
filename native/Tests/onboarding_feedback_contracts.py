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
