import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HUD = (ROOT / "Sources/OpenVoiceFlow/HUDController.swift").read_text()
APP = (ROOT / "Sources/OpenVoiceFlow/AppController.swift").read_text()


class HUDWiringContracts(unittest.TestCase):
    def test_nonactionable_hud_releases_pointer_and_uses_bottom_right_anchor(self):
        self.assertIn("panel?.ignoresMouseEvents = HUDPresentationPolicy.letsMouseThrough(kind)", HUD)
        self.assertIn("HUDPresentationPolicy.origin(in: frame, size: size)", HUD)
        self.assertIn("panel.setFrame(NSRect(origin: origin, size: size)", HUD)
        self.assertNotIn("frame.midX - size.width / 2", HUD)

    def test_delivery_receipts_use_short_state_specific_dwell(self):
        self.assertIn("HUDPresentationPolicy.dwell(for: delivered ? .routineReceipt : .copyRequired)", APP)
        self.assertIn(
            "hud.show(.recovery(notice), autoHideAfter: HUDPresentationPolicy.dwell(for: .copyRequired))", APP
        )
        self.assertIn("case .recovery: return .copyRequired", HUD)
        self.assertIn('Image(systemName: "exclamationmark.triangle.fill")', HUD)
        self.assertNotIn("hud.show(.result(tail: notice), autoHideAfter: 6)", APP)
        self.assertNotIn('hud.show(.result(tail: "Copied — paste manually"), autoHideAfter: 6)', APP)

    def test_stale_display_does_not_hold_hud_offscreen(self):
        self.assertIn("NSScreen.screens.contains(where: { $0 === activeScreen })", HUD)
        self.assertIn("activeScreen = nil", HUD)

    def test_error_actions_remain_clickable(self):
        self.assertIn("case .error: return .actionableError", HUD)
        self.assertIn("panel.ignoresMouseEvents = true", HUD)


if __name__ == "__main__":
    unittest.main()
