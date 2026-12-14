from pathlib import Path

PRIVACY = (Path(__file__).resolve().parents[1] / "PRIVACY.md").read_text()


def test_current_privacy_policy_matches_default_off_clipboard_copy():
    assert "Copy finished dictation to clipboard" in PRIVACY
    assert "off by default for ordinary paste success and paste-disabled mode" in PRIVACY
    assert "an unverified editor never triggers automatic Copy when the setting is off" in PRIVACY
    assert "cannot verify an editor, the finished result is instead copied" not in PRIVACY
    assert "legacy stored `true`" in PRIVACY
    assert "on by default from v0.6.10" not in PRIVACY
    assert "other apps and clipboard managers" in PRIVACY.lower()
    assert "Only explicit Copy or paste dispatch records" not in PRIVACY
    assert "Explicit Copy replaces the clipboard only when requested" not in PRIVACY
