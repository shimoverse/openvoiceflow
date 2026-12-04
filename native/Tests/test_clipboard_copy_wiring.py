from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DASHBOARD = (ROOT / "native/Sources/OpenVoiceFlow/DashboardView.swift").read_text()
RESULTS = (ROOT / "native/Sources/OpenVoiceFlow/PendingResultsView.swift").read_text()


def test_settings_exposes_independent_default_on_clipboard_toggle():
    assert 'settingsToggle("Paste automatically", isOn: bind(\\.autoPaste))' in DASHBOARD
    assert 'settingsToggle("Copy finished dictation to clipboard", isOn: bind(\\.copyToClipboard))' in DASHBOARD
    assert "Clipboard managers can retain copied dictation" in DASHBOARD


def test_review_results_does_not_claim_copy_requires_a_click():
    assert "Copy is explicit" not in RESULTS
    assert "may be copied automatically" in RESULTS
