"""Keep the dashboard, menu link and discovery shortcuts in sync with Settings."""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / "native" / "Sources" / "OpenVoiceFlow"
DASHBOARD = (ROOT / "DashboardView.swift").read_text()


def test_model_and_paste_links_open_the_tab_that_owns_the_target():
    routing = DASHBOARD.split("private func openDiscoveryItem(", 1)[1].split("// MARK: sidebar", 1)[0]
    model_link = routing.split("case .compare, .parakeet:", 1)[1].split("case .paste:", 1)[0]
    paste_link = routing.split("case .paste:", 1)[1].split("case .dictionary:", 1)[0]
    menu_link = DASHBOARD.split(".onChange(of: controller.showModelGuide,", 1)[1].split(".onAppear", 1)[0]
    offer = DASHBOARD.split("private func tryParakeet()", 1)[1].split("private var newsBell", 1)[0]

    for link in (model_link, menu_link, offer):
        assert "settingsTab = .speech" in link and "pane = .settings" in link
    assert "settingsTab = .paste" in paste_link and "pane = .settings" in paste_link
    assert "case .speech: speechSettings" in DASHBOARD
    assert "case .paste: pasteCard" in DASHBOARD
    assert "settingsTab = .privacy; pane = .settings" in DASHBOARD
    speech = DASHBOARD.split("private var speechSettings:", 1)[1].split("private var privacySettings:", 1)[0]
    assert "LocalModelIcon(model: activeModel" in speech
    assert ".sheet(item: $guide)" in speech
    assert ".id(DiscoveryItem.parakeet)" in speech


def test_paste_preference_maps_both_previous_choices_and_does_not_hide_the_risk():
    paste = DASHBOARD.split("private var pasteCard:", 1)[1].split("private var speechSettings:", 1)[0]
    visible, advanced = paste.split('settingsDisclosure("Advanced paste options")', 1)
    assert 'Picker("Paste into", selection: $pasteAtCursor)' in visible
    assert 'Text("Current field").tag(true)' in visible
    assert 'Text("Original field only").tag(false)' in visible
    assert "controller.settings.autoPaste || controller.pasteShortcut != .off" in visible
    assert "Known password fields are skipped" in visible
    assert "an unidentified field could still be a password field" in visible
    assert ".id(DiscoveryItem.paste)" in visible
    assert "Clipboard managers can retain text" in visible
    assert "Prepare VS Code accessibility" in advanced
