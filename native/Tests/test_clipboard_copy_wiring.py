from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DASHBOARD = (ROOT / "native/Sources/OpenVoiceFlow/DashboardView.swift").read_text()


def test_settings_exposes_independent_opt_in_clipboard_toggle():
    assert 'settingsToggle("Paste automatically", isOn: bind(\\.autoPaste))' in DASHBOARD
    assert 'settingsToggle("Copy finished dictation to clipboard", isOn: clipboardCopyBinding)' in DASHBOARD
    assert "controller.settings.selectClipboardCopy(enabled)" in DASHBOARD
    assert "Off by default. Paste briefly uses the clipboard" in DASHBOARD
    assert "restores your previous copy unless you copy something else" in DASHBOARD
    assert (
        "@AppStorage(DestinationAccess.cursorPasteKey) private var pasteAtCursor = "
        "DestinationAccess.cursorPasteDefault"
    ) in DASHBOARD
    assert 'settingsToggle("Paste at cursor", isOn: $pasteAtCursor)' in DASHBOARD
    assert "including password fields" in DASHBOARD
    assert "Turn off to require the original editable field" in DASHBOARD
    assert "Non-private dictation goes to History" in DASHBOARD
    assert "if controller.settings.copyToClipboard" not in DASHBOARD
    assert "Clipboard managers can retain text" in DASHBOARD


def test_history_copy_preserves_the_clipboard_if_the_write_fails():
    history = DASHBOARD.split("private var historyPane: some View", 1)[1].split("// MARK:", 1)[0]
    assert "if Paster.copy(entry.text)" in history
    assert "NSPasteboard.general.clearContents()" not in history
    assert history.index("if Paster.copy(entry.text)") < history.index("controller.historyCopied(entry.id)")
    assert "copyFeedback.markCopied(entry.id)" in history
