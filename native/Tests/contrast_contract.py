"""Opaque palette contract for normal-size labels (translucent overlays need visual QA)."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / "Sources" / "OpenVoiceFlow"
TOKENS = (ROOT / "DesignTokens.swift").read_text()
ONBOARDING = (ROOT / "OnboardingView.swift").read_text()
DASHBOARD = (ROOT / "DashboardView.swift").read_text()
CSAT = (ROOT / "CsatView.swift").read_text()


def token(name):
    match = re.search(r"static let " + name + r" = Color\(hex: 0x([0-9A-Fa-f]{6})\)", TOKENS)
    assert match, name
    return int(match.group(1), 16)


def role(source, declaration, scheme):
    term_pattern = r"(?:DT\.\w+|Color\(hex: 0x[0-9A-Fa-f]{6}\)|\.white)"
    if source is ONBOARDING:
        terms = re.findall(r"\b" + declaration + r": (" + term_pattern + r")", source)
        assert len(terms) == 2, declaration
        term = terms[0 if scheme == "dark" else 1]
    else:
        match = re.search(r"var " + declaration + r": Color \{ dark \? (" + term_pattern +
                          r") : (" + term_pattern + r") \}", source)
        assert match, declaration
        term = match.group(1 if scheme == "dark" else 2)
    if term.startswith("DT."):
        return token(term[3:])
    if term == ".white":
        return 0xFFFFFF
    return int(re.search(r"0x([0-9A-Fa-f]{6})", term).group(1), 16)


def contrast(a, b):
    def luminance(color):
        parts = [(color >> shift & 255) / 255 for shift in (16, 8, 0)]
        linear = [v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4 for v in parts]
        return sum(v * weight for v, weight in zip(linear, (0.2126, 0.7152, 0.0722)))
    light, dark = sorted((luminance(a), luminance(b)), reverse=True)
    return (light + 0.05) / (dark + 0.05)


class ContrastContract(unittest.TestCase):
    def test_tertiary_normal_text_on_opaque_and_translucent_cards(self):
        for scheme in ("dark", "light"):
            ground = token("winDark" if scheme == "dark" else "winLight")
            card_base = 0xFFFFFF if scheme == "dark" else 0x000000
            alpha = .04 if scheme == "dark" else .035
            card = sum(round(((card_base >> shift) & 255) * alpha +
                             ((ground >> shift) & 255) * (1 - alpha)) << shift
                       for shift in (16, 8, 0))
            for surface in (ground, card, token("cardDark") if scheme == "dark" else 0xFFFFFF):
                with self.subTest(scheme=scheme, surface=hex(surface)):
                    self.assertGreaterEqual(contrast(role(ONBOARDING, "ink3", scheme), surface), 4.5)
                    self.assertGreaterEqual(contrast(role(DASHBOARD, "ink3", scheme), surface), 4.5)

    def test_success_label_on_light_card(self):
        self.assertIn('eyebrow("YOUR FIRST WORDS", color: dark ? DT.moss : DT.mossLight)', DASHBOARD)
        self.assertIn('.foregroundStyle(scheme == .dark ? DT.moss : DT.mossLight)', ONBOARDING)
        self.assertGreaterEqual(contrast(token("mossLight"), 0xFFFFFF), 4.5)

    def test_csat_button_text_on_accent(self):
        self.assertIn('.foregroundStyle(dark ? DT.inkLight : .white)', CSAT)
        for foreground, background in ((token("inkLight"), token("emberDark")),
                                       (0xFFFFFF, token("emberLight"))):
            self.assertGreaterEqual(contrast(foreground, background), 4.5)


if __name__ == "__main__":
    unittest.main()
