# Context-aware rewrite: local implementation evidence

Status: **local, unsigned development implementation; not release-ready**. Base `6fb2388c0de214da4a2d5d3237a349f99a6f36d8`, branch `fix/context-aware-rewrite`. No push, PR, release, installed-app launch/settings change, cloud generation or paid API use. macOS deployment target 14.0, version/build fields and Sparkle identity remain unchanged.

Latest P1/P2 follow-up evidence and superseding completion/retention semantics: [REWRITE_BLOCKER_VALIDATION.md](REWRITE_BLOCKER_VALIDATION.md).

## Delivered

- Explicit optional Apple Foundation Models backend, available only when the system model is ready; old Off and cloud selections decode unchanged. A fresh tool-free local session per take, bounded input/output and a 20-second outcome deadline. Late provider results cannot mutate delivery state.
- Exact bundle routing: Discord, native Claude and the locally verified ChatGPT/Codex identity `com.openai.codex` → AI Prompt; Slack, Notes, browsers and unknown identities → Human. Global/per-app overrides; raw-aware menu/Settings and recording HUD. No browser origin/title/composer detection.
- Fn event captures app/PID, backend/model, mode and style before asynchronous UI dispatch, without AX calls. Immutable take IDs prevent obsolete results from delivering; retry retains the original snapshot. Local pending recovery has explicit Copy/Dismiss and session-only retention without eviction; copy needed results before quitting.
- Provider transport contracts preserve trusted/user-data separation and typed fallback; conservative output validation rejects observed answer/refusal, translation, correction reversal, uncertainty/negation loss and protected-token changes. No semantic guarantee is claimed.

## Significant incomplete acceptance criteria

1. **Follow-up restores automatic paste for stable editable fields.** Capture is start-bound, before audio and only in the event-time app; release and final delivery revalidate the same window/field. The old permanently-false eventBoundField gate is removed. A same-app field switch between physical keydown and accepted start remains an explicitly accepted residual race; this is not event-bound field proof.
2. App-by-app real-Mac QA (Discord/Slack/Notes/native AI/browser), physical microphone/Fn testing and the Copy window's visual/accessibility checks remain incomplete. The follow-up isolated AppKit fixture passed actual paste/read-back, clipboard restoration, changed fields and secure fields. Denied AX is injected. The original baseline meeting UI fixture failure is not counted as a pass.
3. Local model quality is experimental and not recommended as a default. Cloud/Ollama generation remains unverified; only their injected transport/output contracts ran. No cloud budget was used.

## RED → GREEN evidence

Meaningful runtime RED failures observed before their corresponding fixes:
- `FAIL: missing key silently reported raw text as successful rewrite` (exit 1, original provider).
- `FAIL: executed translation or removed negation/uncertainty` (exit 1, actual-generation regression cases).
- `FAIL: real local output reversed spoken correction` (exit 1).
- `FAIL: malformed response did not retain its typed fallback reason` (exit 1).
- `Fatal error: New take retained cancelled predecessor working state` (exit 1, extracted production controller method against real isolated MeetingStore).
- Spanish opening punctuation loss also reproduced against the validator before the guard.

New lifecycle, delivery, snapshot, transport-injection, explicit-selection and timeout APIs additionally had compile-RED missing-contract runs; those are **not** represented as runtime regression failures. Their final executable behavior tests pass.

Initial ce71632 commands/results (full-suite results below are historical unless explicitly re-run in the follow-up section):
- `bash native/scripts/test-rewrite-contracts.sh`: PASS settings/Off migration, explicit available/unavailable local selection, routing/manual overrides, both-mode fallback, timeout/cancellation, protected tokens, lifecycle recovery, Fn debounce/event-to-main switch, and all provider transport contracts (no network).
- `bash native/scripts/test-delivery-contracts.sh`: PASS stale operation, changed target, newer clipboard, final-dispatch focus race, ownership-guarded restore.
- `python3 native/Tests/meeting_notes_controller_concurrency.py` with worktree scratch: PASS real production start/retry methods and isolated meeting store.
- Existing `test-meeting-contracts`, `test-meeting-asr-contracts`, `test-meeting-summary-quality`, `test-meeting-notes-presentation`, `test-whistle-contracts`, `test-update-check-status`: PASS.
- Full Python suite using installed Homebrew pytest and isolated HOME: **318 passed, 2 skipped**. Skips: separate website checkout and optional legacy rumps dependency.
- XcodeGen + full unsigned Debug `xcodebuild` (arm64 and x86_64): **BUILD SUCCEEDED**. Existing deprecation/Intel unreachable-code/AppIntents warnings remain. Generated project is restored before commit, not hand-edited or committed.
- `git diff --check`: PASS.

## Actual local generation: 50 synthetic inputs × 2 modes

The checked-in corpus and `LocalRewriteEvaluation.swift` were exercised against Apple's actual available local model. No customer transcripts/settings were loaded. Private, gitignored outputs: `.build/context-rewrite/local-evaluation-verified.json` (provider output, validation decision, final text, per-output labels and latency).

Final finite-corpus review:
- **100 outputs**; **12 raw fallbacks** (AI Prompt 5/50, Human 7/50).
- **3 changed final texts**: two faithful filler/punctuation cleanups and one removal of a notes preamble. **97 final texts unchanged**, including raw fallbacks. Therefore “no bad final output” is NOT evidence of strong rewrite utility.
- Model generation itself failed the rewrite contract on 12 outputs, including an answer with invented code claims, a refusal, translations, a reversed correction and changed code/punctuation. All 12 were rejected to full raw.
- The 100 final results were agent-reviewed with explicit pass/fail labels: zero answer-shaped final results or invented facts in this finite corpus. This is not independent human review or a future-zero-errors guarantee.
- Median local generation+validation latency: AI Prompt 0.435 s, Human 0.430 s; maximum 1.265 s on this Mac. This is not end-to-end microphone/transcription/paste latency.

The system model remains **opt-in experimental**, not recommended. Browser auto-detection, app-by-app device QA, external-provider quality evaluation and signed release remain separate gates. The follow-up intentionally uses accepted-start rather than event-bound field identity.


## Integration follow-up: stable-field delivery and noisy speech

No installed app/settings, microphone, permissions, cloud APIs, release metadata, other checkout or board were changed. No agents were delegated. Generated project changes were restored before the local follow-up commit.

### Runtime RED then GREEN

- Stable owner-boundary regression: `FAIL: stable acquired focused field never dispatches; automatic paste is permanently disabled` (exit 1). Now production Paster with injected OS boundaries dispatches for the stable same-app/window/field; changed/secure/noneditable/unverifiable targets retain Copy without clipboard writes.
- Failed temporary clipboard write: RED lost the saved clipboard; GREEN restores only the write's ownership. Lazy-snapshot races abort before replacement.
- `FAIL: cancellation during final focus query still dispatches stale paste`: final operation check moved after focus query; GREEN.
- `FAIL: cancellation shortened post-dispatch clipboard consumption wait`: wait no longer shortens when the caller is cancelled; GREEN.
- Actual rendered production cleanup card: RED had 3 popup pickers; GREEN has exactly one provider and one mode picker. Fixture controller is in-memory; no production stores/settings/key reads.

### Follow-up checks actually run

- `bash native/scripts/test-delivery-contracts.sh`: PASS, including production Paster owner-boundary cases, recovery, snapshot race, failed write and cancellation-safe wait.
- `bash native/scripts/test-rewrite-contracts.sh`: PASS (routing/settings/provider/lifecycle/Fn contracts; no network).
- Extracted production controller + isolated meeting store concurrency harness: PASS. Physical Fn/microphone is not implied.
- `python3 native/Tests/rewrite_settings_ui.py`: PASS real-Mac production view rendered with one provider picker.
- `DestinationAppFixture.swift`, compiled with production Paster/DictationDestination into a separate QA app: PASS actual synthetic text inserted into intended field; prior clipboard bytes restored; changed field at release and final delivery blocked; empty secure field blocked. No permission gate occurred. The initial fixture omitted the standard Edit/Paste menu and could not receive Cmd-V; adding that fixture-only menu corrected the harness. No product workaround was used.
- XcodeGen + unsigned Debug xcodebuild: `BUILD SUCCEEDED`. The full pytest and all historical meeting scripts were not rerun in this follow-up; their prior results above are not new evidence.

### Focused noisy-speech local evaluation

50 new synthetic noisy inputs × both modes = 100 actual Apple local generations. Expected cleanup targets were authored before generation. No prompt or production validator tuning was made to this corpus; local rewriting remains opt-in experimental.

- Fully cleaned, faithful outputs: **42/100**.
- Additional partial filler removal: **4**; unresolved changed corrections: **5**; unchanged: **48**.
- **9 raw fallbacks**, included in unchanged results, not counted as cleanup successes.
- One accepted awkward/mutated correction: “The estimate is certain no wait it is uncertain” became “The estimate is uncertain no wait it is uncertain.” Final uncertainty remained, but this is a quality/meaning-risk failure, not successful cleanup. No answer or invented final fact was observed in this finite corpus; this is agent review, not independent human qualification.
- fillers: 26/40 fully cleaned.
- corrections: 6/40 fully cleaned.
- repetitions: 10/20 fully cleaned.
- Median local generation/validation: 0.424 s; maximum 1.135 s. Not end-to-end dictation latency.

Synthetic-only private evidence: `.build/context-followup/noisy-evaluation-reviewed.json` (input, expected, actual provider output, fallback, final output, explicit review and latency); summary in `noisy-summary.json`. Corpus and evaluation runner are checked in; generated outputs remain gitignored. Reproduce by compiling `NoisyRewriteEvaluation.swift` with the same production sources as `LocalRewriteEvaluation.swift`, then pass the noisy fixture JSON and a private output path.

Residual risks: same-app field changes between keydown/start; AX sampling and final-check-to-event races; synthetic Cmd-V consumption later than 250 ms; incomplete/unreadable clipboard representations are not independently qualified; unsupported rich editors may conservatively recover Copy; no app-by-app Discord/Slack/browser or physical speech QA. Do not claim universally safe insertion or release readiness.
