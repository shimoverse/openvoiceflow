# Rewrite integration blockers: local follow-up

Base: `198feec96a5f7824b4c19b4f82f1b373ad2d2329`, preserving its exact Robinhood Platinum→Gold/entity-order and appended-answer protections without changes to `RewriteRouting.swift` or `RewriteContracts.swift`. Work remained on `fix/context-aware-rewrite`. No installed OpenVoiceFlow app/settings, security prompts, credentials, cloud APIs, other checkout, board, push or release were used. No subagents.

## Changes and runtime RED → GREEN

1. **Downgrade-safe on-device choice.** Before the fix, encoding `.onDevice` made the actual shipped Settings decoder throw, which would reset all preferences including `shareAnalytics=false`. Runtime RED: `actual old Settings decoder rejects onDevice and resets all preferences, including analytics opt-out`. New files encode legacy `backend: "none"` plus `onDeviceRewrite: true`; the current app resolves that pair to on-device, while an old app safely reads raw. An old-app save discards the unknown marker, so a later upgrade remains raw rather than re-enabling generation. Earlier development files containing `backend: "onDevice"` migrate. All existing backend selections and every existing settings field are compared through the actual old decoder. The exact old file is checked in as a fixture for shallow CI; only symbol names are renamed when compiling it alongside current types. No actual settings file is opened or saved.

2. **Post-dispatch cancellation rechecked.** The `5f94364` cancellation-independent 250 ms wait remains unchanged. The production Paster test now cancels at dispatch and simulates a destination reading at 75 ms: it reads dictated text, then the old clipboard is restored after the bounded wait. This is not an unlimited consumption guarantee: CGEvent/NSPasteboard provides no destination acknowledgement. An app reading after 250 ms can still race restoration. That API limitation is documented, not hidden or reported as solved; no security permission change was attempted.

3. **Honest completion.** Runtime RED: `copyAvailable marked insertion/first success/history before explicit Copy`. Exact production controller methods now retain pending text and truthful HUD notices without history, first-success dates, last-completed transcript or completion counters until a successful explicit Copy or paste dispatch. Failed Copy leaves the result available. Repeated Copy or Copy after dispatch does not double-count. A take dispatched before becoming superseded still records completion, without replacing the new take’s HUD/transcript. Tests use in-memory clipboard/history/network boundaries; they do not send analytics.

4. **No silent 10-result eviction.** Runtime RED: `the eleventh uncopied result silently evicts earlier private text`. Thirteen uncopied results, including the oldest full transcript, now survive. Results remain in memory until explicit Dismiss or quit; this deliberately trades the old eviction cap for session memory growth. The UI warns about quit. No new transcript persistence or cloud store was added.

5. **Named manual target.** Runtime RED: `unidentified current-app action silently changes GLOBAL rewrite mode`. Unknown/empty/self app identifiers are rejected by the actual controller setter, never treated as global changes. A small workspace-activation tracker preserves the last external app when our UI becomes active; the menu names the app and exact bundle ID and discloses last-active provenance. Its label and action use the same captured value; it does not re-read frontmost in the action. All browser windows/tabs are covered by this explicit per-app choice, not site detection.

6. **Existing completion usage preserved.** On genuine completion, existing local `dictationCompleted` counters are incremented exactly once. Existing `syncIfDue` is invoked only when current `shareAnalytics` is enabled, retaining its own opt-out and throttle guards. Opt-out still permits the existing private/local counter but never requests a sync. No new analytics event, field, service or transcript payload is introduced.

## Verification performed

- `bash native/scripts/test-rewrite-contracts.sh`: includes original exact-incident guards, lifecycle/transport/routing, actual old decoder, exact controller completion and override methods, and target tracker contracts. PASS through the full pytest native-contract runner.
- `bash native/scripts/test-delivery-contracts.sh`: PASS, including delayed consumer under cancellation, clipboard ownership, changed/secure/unverifiable destinations and stable dispatch.
- Full pytest, isolated HOME: **318 passed, 2 skipped**. Skips are the separate website checkout and optional legacy rumps dependency. An obsolete stored-property-spelling assertion was replaced by the executable default/downgrade contract, rather than changing the product default.
- Production controller/isolated meeting-store concurrency: PASS.
- Existing meeting, meeting-ASR, summary-quality, notes-presentation, Whistle and update-check scripts: PASS.
- XcodeGen + full unsigned Debug native build: **BUILD SUCCEEDED**. macOS 14 deployment, versions and Sparkle identity unchanged. Generated project restored before commit.
- `python3 native/Tests/rewrite_browser_target_ui.py`: **PASS real Mac** with already-running `com.brave.Browser`. Browser activation → QA window becomes frontmost → actual production mode-menu label identifies Brave → actual AX menu selection applies only Brave’s AI Prompt override in an in-memory controller. No browser page/title/URL content was read; no browser navigation or user settings write. The first harness checked before the asynchronous menu action completed; it now waits boundedly for the observable setting, without altering production behavior.

The fixture export initially suffered tool-output redaction of the harmless `needsAPIKey` type annotation; it was replaced with exact local Git bytes, and the actual old-decoder contract passed. This harness repair is not presented as a product regression.

## Remaining qualification / limitations

- No installed-app status-menu, Safari/Chrome, physical Fn/microphone, VoiceOver, or pending-window visual QA in this follow-up. The real-Mac browser fixture exercises the production mode-menu component, not the whole installed app.
- Clipboard consumption beyond 250 ms cannot be acknowledged by the current synthetic-paste API. Same-app keydown-to-accepted-start and final-check-to-event races remain as previously documented.
- Session recovery is intentionally not durable across quit/crash and is no longer size-capped; explicit Dismiss releases entries.
- On-device rewrite quality remains experimental. No new local-generation eval or cloud evaluation was run here, and no semantic guarantee is inferred from prompt/validator tests.

Local logs and generated harnesses: `.build/release-blockers/` (gitignored). Synthetic fixture sources and executable contracts are checked in. This is a local development fix, not release qualification.
