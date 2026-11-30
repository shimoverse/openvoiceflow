# Context-aware rewrite: local implementation evidence

Status: **local, unsigned development implementation; not release-ready**. Base `6fb2388c0de214da4a2d5d3237a349f99a6f36d8`, branch `fix/context-aware-rewrite`. No push, PR, release, installed-app launch/settings change, cloud generation or paid API use. macOS deployment target 14.0, version/build fields and Sparkle identity remain unchanged.

## Delivered

- Explicit optional Apple Foundation Models backend, available only when the system model is ready; old Off and cloud selections decode unchanged. A fresh tool-free local session per take, bounded input/output and a 20-second outcome deadline. Late provider results cannot mutate delivery state.
- Exact bundle routing: Discord, native Claude and the locally verified ChatGPT/Codex identity `com.openai.codex` → AI Prompt; Slack, Notes, browsers and unknown identities → Human. Global/per-app overrides; raw-aware menu/Settings and recording HUD. No browser origin/title/composer detection.
- Fn event captures app/PID, backend/model, mode and style before asynchronous UI dispatch, without AX calls. Immutable take IDs prevent obsolete results from delivering; retry retains the original snapshot. Local pending recovery has explicit Copy and bounded retention.
- Provider transport contracts preserve trusted/user-data separation and typed fallback; conservative output validation rejects observed answer/refusal, translation, correction reversal, uncertainty/negation loss and protected-token changes. No semantic guarantee is claimed.

## Significant incomplete acceptance criteria

1. **Automatic paste is deliberately disabled for all current hotkey captures.** Async AX enrichment cannot prove event-time field identity; `eventBoundField` is false. Results are functional via menu → Review results / Copy. The serialized delivery transaction is behavior-tested but no actual app/field is yet eligible. Do not call this a completed auto-paste fix.
2. App-by-app real-Mac QA (Discord/Slack/Notes/native AI/browser), secure fields, AX denial and the Copy window's visual/accessibility checks were not completed. The baseline meeting UI fixture attempt failed with `fixture window unavailable`; it was not counted as a pass.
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

Final commands/results:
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

The system model remains **opt-in experimental**, not recommended. Browser auto-detection, event-bound paste eligibility, device QA, external-provider quality evaluation and signed release remain separate gates.
