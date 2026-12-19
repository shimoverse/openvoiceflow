"""Behavior contracts for native leaderboard identity and failure handling."""

import re
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
NATIVE_SOURCES = ROOT / "native" / "Sources" / "OpenVoiceFlow"


def test_leaderboard_display_name_normalizes_once_at_commit(tmp_path: Path) -> None:
    """Client normalization must match the server's public-name boundary."""
    if shutil.which("xcrun") is None:
        pytest.skip("Swift contract requires the macOS Xcode toolchain")

    harness = tmp_path / "main.swift"
    harness.write_text(
        r"""
import Foundation

@main
struct Runner {
    static func main() {
        precondition(LeaderboardDisplayName.normalize("  Mac Mini  ") == "Mac Mini")
        precondition(LeaderboardDisplayName.normalize("A\nB") == "AB")
        precondition(LeaderboardDisplayName.normalize("   ") == nil)
        precondition(LeaderboardDisplayName.normalize(String(repeating: "x", count: 45))?.count == 40)
    }
}
""",
        encoding="utf-8",
    )
    binary = tmp_path / "name-contract"
    result = subprocess.run(
        [
            "xcrun",
            "swiftc",
            "-parse-as-library",
            str(NATIVE_SOURCES / "LeaderboardDisplayName.swift"),
            str(harness),
            "-o",
            str(binary),
        ],
        text=True,
        capture_output=True,
        check=False,
    )
    assert result.returncode == 0, result.stderr
    run_result = subprocess.run([str(binary)], text=True, capture_output=True, check=False)
    assert run_result.returncode == 0, run_result.stderr


def test_fresh_identity_is_persisted_before_first_sync() -> None:
    """The native owner contract checks both fresh restart and failed-read protection."""
    if sys.platform != "darwin" or shutil.which("swiftc") is None:
        pytest.skip("Swift contract requires the macOS Swift toolchain")
    result = subprocess.run(
        ["bash", str(ROOT / "native/scripts/test-remaining-stores.sh")],
        text=True,
        capture_output=True,
        check=False,
    )
    assert result.returncode == 0, result.stdout + result.stderr


def test_uncertain_local_analytics_does_not_enter_network_sync() -> None:
    """A temporary device ID or reset counters must not replace the server snapshot."""
    analytics = (NATIVE_SOURCES / "AnalyticsStore.swift").read_text(encoding="utf-8")
    for name in ("syncIfDue", "syncNow"):
        method = analytics.split(f"func {name}(controller: AppController", 1)[1].split("\n    }", 1)[0]
        guard = method.split("let identity =", 1)[0].split("Task {", 1)[0]
        assert "!controller.analyticsIdentity.storageFailed" in guard
        assert "!controller.usageCounters.storageFailed" in guard


def test_uncertain_history_aggregate_never_reaches_analytics_transport() -> None:
    """Exercise the production sync owner with synthetic malformed files and an inert transport."""
    if sys.platform != "darwin" or shutil.which("swiftc") is None:
        pytest.skip("Swift contract requires the macOS Swift toolchain")
    result = subprocess.run(
        ["bash", str(ROOT / "native/scripts/test-analytics-sync.sh")],
        text=True,
        capture_output=True,
        check=False,
    )
    assert result.returncode == 0, result.stdout + result.stderr


def test_share_view_never_uses_an_unpersisted_device_id() -> None:
    """Both the initial task and the retry action must stop at the UI owner boundary."""
    share = (NATIVE_SOURCES / "ShareView.swift").read_text(encoding="utf-8")
    assert "else if analyticsIdentity.storageFailed" in share
    task = share.split(".task(id:", 1)[1].split("\n    }", 1)[0]
    assert "!analyticsIdentity.storageFailed" in task.split(" {", 1)[0]
    assert task.count("guard controller.settings.shareAnalytics, !analyticsIdentity.storageFailed else { return }") == 2
    retry = share.split('Button("Try again")', 1)[1].split("\n", 1)[0]
    assert "guard !analyticsIdentity.storageFailed else { return }" in retry


def test_nickname_commit_syncs_once_and_failures_are_retryable() -> None:
    """The field must not upload keystrokes or hide a failed leaderboard request."""
    dashboard = (NATIVE_SOURCES / "DashboardView.swift").read_text(encoding="utf-8")
    analytics = (NATIVE_SOURCES / "AnalyticsStore.swift").read_text(encoding="utf-8")

    assert "@State private var leaderboardNameDraft" in dashboard
    assert "@FocusState private var leaderboardNameFocused" in dashboard
    assert 'TextField("Display name", text: $leaderboardNameDraft)' in dashboard
    assert ".onSubmit { commitLeaderboardName() }" in dashboard
    assert ".onChange(of: leaderboardNameFocused)" in dashboard
    assert "func commitLeaderboardName()" in dashboard
    assert "await analyticsClient.syncNow(controller: controller)" in dashboard
    assert "await analyticsClient.fetchLeaderboard" in dashboard
    assert 'button: "Try again"' in dashboard
    assert "analyticsClient.leaderboardError" in dashboard
    assert "analyticsClient.syncError" in dashboard
    assert "displayNameBinding" not in dashboard
    assert r"ForEach(Array(revealed.enumerated()), id: \.offset)" in dashboard

    assert "@Published private(set) var leaderboardError: String?" in analytics
    assert "@Published private(set) var syncError: String?" in analytics
    assert "func syncNow(controller: AppController) async -> Bool" in analytics
    assert "(200..<300).contains(http.statusCode)" in analytics


def test_opening_leaderboard_republishes_saved_totals_before_fetching() -> None:
    """Existing installations must restore their row without another dictation."""
    dashboard = (NATIVE_SOURCES / "DashboardView.swift").read_text(encoding="utf-8")

    pane = dashboard.split("@ViewBuilder private var leaderboardPane", 1)[1].split(
        "@ViewBuilder private func leaderboardCard", 1
    )[0]
    refresh = dashboard.split("private func refreshLeaderboard() async", 1)[1].split(
        "private func commitLeaderboardName()", 1
    )[0]

    assert "await refreshLeaderboard()" in pane
    assert refresh.index("await analyticsClient.syncNow(controller: controller)") < refresh.index(
        "await analyticsClient.fetchLeaderboard"
    )


def test_rank_and_time_keep_their_width_inside_the_highlight() -> None:
    """#264 used to break after #26, and both ends touched the tint."""
    dashboard = (NATIVE_SOURCES / "DashboardView.swift").read_text(encoding="utf-8")
    row = dashboard.split("private func leaderboardRow(", 1)[1].split("private static func medal", 1)[0]
    rank, rest = row.split("Text(name)", 1)
    assert ".fixedSize()" in rank
    assert ".frame(minWidth: BoardLayout.rankColumn" in rank
    assert ".lineLimit(1)" in rest.split("if isYou", 1)[0]
    time = rest.split("Text(Self.hoursMinutes(minutes)", 1)[1]
    inset = time.index(".padding(.horizontal, BoardLayout.inset)")
    assert time.index(".fixedSize()") < inset < time.index(".background(")
    assert "BoardLayout.rankColumn" in _masked_tail_source(dashboard)


def test_first_rank_waits_for_a_visible_successful_visit() -> None:
    """Loading, missing ranks, failures and background fetches must not spend the welcome."""
    dashboard = (NATIVE_SOURCES / "DashboardView.swift").read_text(encoding="utf-8")
    refresh = dashboard.split("private func refreshLeaderboard() async", 1)[1].split(
        "private func commitLeaderboardName", 1
    )[0]
    decision = refresh.split("await analyticsClient.fetchLeaderboard", 1)[1].split("showRankWelcome = true", 1)[0]
    for condition in ("!Task.isCancelled", "pane == .leaderboard", "controller.settings.shareAnalytics",
                      "!hasWelcomedLeaderboardRank", "analyticsClient.leaderboardError == nil",
                      "analyticsClient.syncError == nil", "you.rank > 0"):
        assert condition in decision
    assert '@AppStorage("hasWelcomedLeaderboardRank")' in dashboard
    pane = dashboard.split("private var leaderboardPane:", 1)[1].split("private func rankWelcome(", 1)[0]
    welcome = pane.split("rankWelcome(you.rank)", 1)[1].split("leaderboardCard(board)", 1)[0]
    assert "guard state == .key, !hasWelcomedLeaderboardRank" in welcome
    motion = welcome.index("if !reduceMotion { confettiStartedAt = Date() }")
    assert welcome.index("hasWelcomedLeaderboardRank = true") < motion
    assert "showRankWelcome = false" in pane.split(".onDisappear", 1)[1]


def _masked_tail_source(dashboard: str, *, code_only: bool = False) -> str:
    """The body of MaskedBoardTail, optionally with comments stripped."""
    body = dashboard.split("private struct MaskedBoardTail: View", 1)[1].split(
        "\n/// A single-field", 1
    )[0]
    if not code_only:
        return body
    return "\n".join(
        line for line in body.splitlines() if not line.lstrip().startswith("//")
    )


def test_board_height_never_doubles_as_a_headcount() -> None:
    """A card sized to the response publishes the user count the API hides.

    api/leaderboard.js caps and filters rows so the endpoint can't be counted.
    Rendering exactly what came back gave that straight back to anyone looking
    at the window: four rows read as four users. The card holds a fixed number
    of slots and masks the rest.
    """
    dashboard = (NATIVE_SOURCES / "DashboardView.swift").read_text(encoding="utf-8")

    assert "private static let boardSlots = 7" in dashboard
    assert "MaskedBoardTail(count: Self.boardSlots - revealed.count," in dashboard
    assert "private struct MaskedBoardTail: View" in dashboard
    assert "Array(board.top.prefix(Self.boardSlots))" in dashboard


def test_masked_rows_withhold_rather_than_invent() -> None:
    """The tail must never render a name, a rank or a total.

    A masked slot stands for a withheld entry. The moment it can draw text it
    can draw a person who isn't there, which is a different product — and a
    dishonest one — from a board that declines to name everyone.
    """
    dashboard = (NATIVE_SOURCES / "DashboardView.swift").read_text(encoding="utf-8")
    tail = _masked_tail_source(dashboard, code_only=True)

    assert "Text(" not in tail, "masked leaderboard rows must not render text"
    assert "displayName" not in tail
    assert "minutesSaved" not in tail
    assert "row.rank" not in tail and "you.rank" not in tail


def test_masked_tail_respects_reduce_motion() -> None:
    """The shimmer is decoration; it stops when the system asks it to."""
    dashboard = (NATIVE_SOURCES / "DashboardView.swift").read_text(encoding="utf-8")
    tail = _masked_tail_source(dashboard)

    assert r"@Environment(\.accessibilityReduceMotion) private var reduceMotion" in tail
    assert "if reduceMotion {" in tail
    assert "rows(t: 0)" in tail


def test_card_does_not_publish_the_reveal_threshold() -> None:
    """Naming the bar lets a reader turn visible names back into a population.

    api/leaderboard.js reveals only rows past REVEAL_MINUTES_SAVED. Printing
    that bar in the card would have told anyone counting the names exactly what
    they were counting — people past an hour — which is most of the way back to
    the headcount the fixed-height board is there to hide.
    """
    dashboard = (NATIVE_SOURCES / "DashboardView.swift").read_text(encoding="utf-8")
    pane = dashboard.split("// MARK: Leaderboard", 1)[1].split("// MARK: Personalize", 1)[0]
    strings = re.findall(r'Text\("((?:[^"\\]|\\.)*)"', pane)

    for shown in strings:
        assert "hour" not in shown.lower(), f"card copy states the reveal bar: {shown!r}"
        assert "60" not in shown, f"card copy states the reveal bar: {shown!r}"


def test_time_back_is_never_called_time_saved() -> None:
    """The figure is typing time avoided, not a net saving.

    minutes(fromWords:) divides the word count by 40 wpm — how long the same
    words would have taken to type. Nothing subtracts the time dictating them
    actually took, so the difference is not a saving and the UI must not call it
    one. Home ("TIME BACK", "you didn't spend typing"), onboarding ("You spoke
    for 4 seconds. Typing that would have taken 18.") and the dashboard manual
    all say this carefully; the leaderboard used to say "saved" and overstated
    the same number.

    The wire field and column stay minutesSaved/minutes_saved — renaming those
    would break already-shipped clients — so this pins the copy, not the schema.
    """
    sources = {
        name: (NATIVE_SOURCES / name).read_text(encoding="utf-8")
        for name in ("DashboardView.swift", "FeedbackView.swift", "OnboardingView.swift")
    }

    for name, text in sources.items():
        shown = re.findall(r'Text\("((?:[^"\\]|\\.)*)"', text)
        shown += re.findall(r'paneTitle\("[^"]*",\s*"((?:[^"\\]|\\.)*)"', text)
        for line in shown:
            assert "time saved" not in line.lower(), f"{name} calls time back a saving: {line!r}"

    dashboard = sources["DashboardView.swift"]
    assert 'paneTitle("Leaderboard", "Ranked by time back.' in dashboard
    assert 'Text(Self.hoursMinutes(minutes) + " back")' in dashboard

    # The divisor still has to be the single source both figures share.
    stores = (NATIVE_SOURCES / "FeatureStores.swift").read_text(encoding="utf-8")
    assert "static let wordsPerMinute = 40.0" in stores
    assert "Int((Double(words) / wordsPerMinute).rounded())" in stores
