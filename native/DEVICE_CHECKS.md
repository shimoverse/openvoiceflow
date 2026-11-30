# On-device verification checklist

## Context-aware rewrite — unreleased, not device-qualified

Automated evidence is in `native/CONTEXT_REWRITE_VALIDATION.md`. Do not equate an unsigned build or synthetic contracts with shipping-app QA. This branch does not alter the installed app/settings.

Release blockers:
- Establish reliable **event-time focused-field identity** without AX calls on the hotkey callback. Current captures are deliberately ineligible for automatic paste; use menu → Review results / Copy. Delayed AX enrichment alone is insufficient.
- Exercise Discord, Slack, Notes, a verified native AI app, browsers/manual overrides, unknown apps, denied AX, secure/noneditable fields, Fn-down-to-main switching, retries, overlapping takes/model swaps and clipboard changes in an isolated real-Mac fixture. Current tests inject these boundaries; they are not app-by-app QA.
- Verify pending results window, Copy, Off controls, unavailable local-model selection, VoiceOver and light/dark layout. Never type into customer fields during QA.
- Re-run and manually label at least 50 synthetic dictations in both modes against actual local generation. Reject answers, invented facts and reversed corrections; report unchanged output and fallback rates, not merely “no crashes.” Local rewrite remains experimental until useful fidelity is demonstrated.
- Evaluate changed cloud/Ollama prompts against the same corpus only under an explicitly authorized existing budget. No cloud generation was authorized for this implementation.
- If event-bound auto-paste is enabled later: test final focus/current-operation/clipboard checks, clipboard permission loss, empty and non-text clipboard restoration, user copy during the 250 ms restoration wait, and delayed consumption after that wait. Report only “paste dispatched,” never confirmed insertion.

Browser origin AND composer detection, consent UX, signing/notarization, Sparkle publication and version bumps are separate work. No browser detection or release is implemented here.


CI compiles the app; these behaviors need a real Mac. Run them before calling
a release verified — they cover everything a compile can't.

1. **Cold launch → hotkey** — quit and relaunch; press the hotkey WITHOUT
   opening the menu bar. It must start listening immediately.
2. **Light mode** — full pass through onboarding, HUD, and dashboard in light
   appearance; nothing should look designed only for dark.
3. **Permissions round-trip** — revoke Accessibility in System Settings; the
   menu header must say dictation is off and the dashboard PERMISSIONS card
   must notice; re-grant must revive dictation without a relaunch.
4. **Live HUD words** — hold the key and talk: words should appear in the HUD
   within a couple of seconds (Whisper latency, not instantly) and update as
   you go. The border/"Listening" cue must be instant on key-down.
5. **Reduce Motion** — enable it; the HUD morph, ink fill, glyph wave, and
   step animations must all fall back to static states.
6. **VoiceOver** — onboarding and the dashboard settings must be navigable;
   the engine chooser rows must announce name, size, and selection.
7. **Auto-update** — an install of the previous version must be offered the
   current one within a check cycle, and the update must apply and relaunch.
8. **Paste across apps** — dictate into TextEdit, a browser text field, and a
   terminal; clipboard contents must be restored afterwards.
9. **Menu-bar squeeze** — on a crowded bar (or a notched laptop), confirm the
   dashboard Home banner appears when the icon is hidden and disappears when
   it's visible again.
