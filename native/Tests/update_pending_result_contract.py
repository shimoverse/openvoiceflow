from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / "native/Sources/OpenVoiceFlow"
app = (ROOT / "OpenVoiceFlowApp.swift").read_text()
controller = (ROOT / "AppController.swift").read_text()
updater = (ROOT / "Updater.swift").read_text()
dashboard = (ROOT / "DashboardView.swift").read_text()


def test_only_active_work_can_delay_an_update():
    busy = app.split("UpdaterController.shared.relaunch.activeWork =", 1)[1].split("#if DEBUG", 1)[0]
    for activity in ("isRecording", "isWorking", "replaying", "meetingOperation",
                     "meetingStore.isRecording", "meetingStore.isTranscribing", "meetingStore.isFinalizing",
                     "meetingStore.notesGenerationID", "modelPreparation.preparing", "analyticsClient.isDeleting"):
        assert "controller." + activity in busy
    for stale in ("lifecycle", "history", "ResultReview", "pending"):
        assert stale not in busy
    assert "relaunch.shouldPostpone(continueInstall)" in updater
    assert "userDriver.dismissUpdateInstallation()" in updater
    assert "progressPanel.show(progress)" in updater
    assert "updater.showUpdateProgress()" in app and "updater.showUpdateProgress()" in dashboard
    assert updater.count("self?.relaunch.reset()") == 2
    assert "ResultReview" not in app + updater + controller + dashboard


def test_updater_uses_the_confirmation_free_user_driver():
    assert "let userDriver = UpdateUserDriver(" in updater
    setup = updater.split("updater = SPUUpdater(", 1)[1].split("\n        )", 1)[0]
    assert "userDriver: userDriver" in setup
    assert "delegate: probe" in setup


def test_history_replaces_review_prompts():
    home = dashboard.split("private var home: some View", 1)[1].split("private var localStorageWarning", 1)[0]
    for stale in ("dictation-results", "Review results", "Copy or dismiss", "Results needing review"):
        assert stale not in app + dashboard + controller
    assert "lifecycle.pending" not in home and "InterruptedDictations" not in home
    assert "historyStore.notePasteIssue(" in controller
    assert 'Label("Check paste"' in dashboard
    assert "Paster.copy(entry.text)" in dashboard


def test_failed_local_store_has_visible_recovery_warning():
    assert "controller.settings.settingsLoadFailed" in dashboard
    assert "history.storageFailed || profileStore.storageFailed" in dashboard
    assert "analyticsIdentity.storageFailed || usageCounters.storageFailed" in dashboard
    assert "OpenVoiceFlow-analytics-opt-out" in dashboard
    assert "changes won't save until the local file is recovered" in dashboard


if __name__ == "__main__":
    test_only_active_work_can_delay_an_update()
    test_updater_uses_the_confirmation_free_user_driver()
    test_history_replaces_review_prompts()
    test_failed_local_store_has_visible_recovery_warning()
    print("Update/result wiring and local recovery warnings passed")
