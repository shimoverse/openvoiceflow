from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / "native/Sources/OpenVoiceFlow"
app = (ROOT / "OpenVoiceFlowApp.swift").read_text()
controller = (ROOT / "AppController.swift").read_text()
updater = (ROOT / "Updater.swift").read_text()
dashboard = (ROOT / "DashboardView.swift").read_text()


def test_update_relaunch_waits_for_unacknowledged_results():
    assert "controller.needsResultReviewBeforeUpdate || controller.isRecording" in app
    assert (
        "historyStore.historyLoadFailed || historyStore.historyWriteFailed || "
        "historyStore.storageFailed"
    ) in controller
    assert "controller.meetingStore.notesGenerationID != nil" in app
    assert "controller.analyticsClient.isDeleting" in app
    assert "controller.replaying" in app
    assert "waitingForResultReview = needsResultReview()" in updater
    assert 'Text("Update waiting for a result")' in app
    assert 'Button("Review results to finish update")' in dashboard


def test_home_only_shows_results_that_still_need_review():
    home = dashboard.split("private var home: some View", 1)[1].split("private var localStorageWarning", 1)[0]
    assert "resultsNeedingReview(historyIsUncertain:" in home
    assert "ForEach(reviewResults)" in home
    assert "ForEach(controller.lifecycle.pending)" not in home
    assert "Completed results remain available in Review results" in home


def test_failed_local_store_has_visible_recovery_warning():
    assert "controller.settings.settingsLoadFailed" in dashboard
    assert "history.storageFailed || profileStore.storageFailed" in dashboard
    assert "analyticsIdentity.storageFailed || usageCounters.storageFailed" in dashboard
    assert "OpenVoiceFlow-analytics-opt-out" in dashboard
    assert "changes won't save until the local file is recovered" in dashboard


if __name__ == "__main__":
    test_update_relaunch_waits_for_unacknowledged_results()
    test_home_only_shows_results_that_still_need_review()
    test_failed_local_store_has_visible_recovery_warning()
    print("Update/result wiring and local recovery warnings passed")
