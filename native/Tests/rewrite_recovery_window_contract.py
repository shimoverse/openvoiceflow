#!/usr/bin/env python3
"""Ensure background rewrite failures reach an actionable macOS panel."""
from pathlib import Path

root = Path(__file__).resolve().parents[2]
app = (root / "native/Sources/OpenVoiceFlow/OpenVoiceFlowApp.swift").read_text()
controller = (root / "native/Sources/OpenVoiceFlow/AppController.swift").read_text()
assert "controller.onRecoveryIssue =" in app and "showRewriteRecovery(issue)" in app, (
    "the app delegate never presents the controller's recovery issue"
)
assert "private func showRewriteRecovery(" in app and "RewriteRecoveryView(" in app, (
    "rewrite recovery panel is not wired to the production view"
)
assert "onRecoveryResolved?()" in controller, (
    "a successful key check must close the stale recovery panel"
)
assert (
    'Button("Fix AI cleanup…")' in app
    and "controller.presentPausedCloudRecovery()" in app
    and "cleanupMenuTitle" in app
), (
    "a paused provider must stay visible and its recovery panel must be reopenable from the menu"
)
print("PASS: production menu and delegate expose provider recovery and close it on success")
