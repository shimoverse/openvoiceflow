from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DASHBOARD = (ROOT / "native/Sources/OpenVoiceFlow/DashboardView.swift").read_text()
RESULTS = (ROOT / "native/Sources/OpenVoiceFlow/PendingResultsView.swift").read_text()


def test_settings_exposes_independent_opt_in_clipboard_toggle():
    assert 'settingsToggle("Paste automatically", isOn: bind(\\.autoPaste))' in DASHBOARD
    assert 'settingsToggle("Copy finished dictation to clipboard", isOn: clipboardCopyBinding)' in DASHBOARD
    assert "controller.settings.selectClipboardCopy(enabled)" in DASHBOARD
    assert "Off by default for successful paste" in DASHBOARD
    assert "In verified mode, an unknown editor triggers Copy for manual paste" in DASHBOARD
    assert '@AppStorage(DestinationAccess.cursorPasteKey) private var pasteAtCursor = false' in DASHBOARD
    assert 'settingsToggle("Paste at cursor", isOn: $pasteAtCursor)' in DASHBOARD
    assert "including password fields" in DASHBOARD
    assert "Dictated text stays in History" in DASHBOARD
    assert "if controller.settings.copyToClipboard" not in DASHBOARD
    assert "Clipboard managers can retain copied dictation" in DASHBOARD


def test_review_results_does_not_claim_copy_requires_a_click():
    assert "Copy is explicit" not in RESULTS
    assert "may be copied automatically when the setting is on or the editor cannot be verified" in RESULTS
