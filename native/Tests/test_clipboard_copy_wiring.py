from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DASHBOARD = (ROOT / "native/Sources/OpenVoiceFlow/DashboardView.swift").read_text()


def test_settings_exposes_independent_opt_in_clipboard_toggle():
    assert 'settingsToggle("Paste automatically", isOn: bind(\\.autoPaste, event: .settingsPasteChanged))' in DASHBOARD
    assert 'settingsToggle("Copy finished dictation to clipboard", isOn: clipboardCopyBinding)' in DASHBOARD
    assert "controller.settings.selectClipboardCopy(enabled)" in DASHBOARD
    assert "Copy is off by default. Paste briefly uses the clipboard" in DASHBOARD
    assert "restores your previous copy unless you copy something else" in DASHBOARD
    assert "After two seconds, paste restores" in DASHBOARD
    assert "Other apps can read the text during those two seconds." in DASHBOARD
    assert (
        "@AppStorage(DestinationAccess.cursorPasteKey) private var pasteAtCursor = "
        "DestinationAccess.cursorPasteDefault"
    ) in DASHBOARD
    assert 'Picker("Paste into", selection: $pasteAtCursor)' in DASHBOARD
    assert 'Text("Current field").tag(true)' in DASHBOARD
    assert 'Text("Original field only").tag(false)' in DASHBOARD
    assert "let canPaste = controller.settings.autoPaste || controller.pasteShortcut != .off" in DASHBOARD
    assert ".disabled(!canPaste)" in DASHBOARD
    assert "Paste at cursor" not in DASHBOARD
    assert "including password fields" in DASHBOARD
    assert "Skips changed fields, password fields and editors macOS can’t verify" in DASHBOARD
    assert "Non-private dictation goes to History" in DASHBOARD
    assert "if controller.settings.copyToClipboard" not in DASHBOARD
    assert "Clipboard managers can retain text" in DASHBOARD


def test_history_copy_preserves_the_clipboard_if_the_write_fails():
    history = DASHBOARD.split("private var historyPane: some View", 1)[1].split("// MARK:", 1)[0]
    assert "if Paster.copy(entry.text)" in history
    assert "NSPasteboard.general.clearContents()" not in history
    assert history.index("if Paster.copy(entry.text)") < history.index("controller.historyCopied(entry.id)")
    assert "copyFeedback.markCopied(entry.id)" in history
