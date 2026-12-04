from pathlib import Path

PRIVACY = (Path(__file__).resolve().parents[1] / "PRIVACY.md").read_text()


def test_current_privacy_policy_matches_default_on_clipboard_copy():
    assert "Copy finished dictation to clipboard" in PRIVACY
    assert "on by default" in PRIVACY
    assert "other apps and clipboard managers" in PRIVACY.lower()
    assert "Only explicit Copy or paste dispatch records" not in PRIVACY
    assert "Explicit Copy replaces the clipboard only when requested" not in PRIVACY
