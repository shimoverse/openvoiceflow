# On-device verification checklist

## Automatic crash reports

On an isolated test Mac, verify that the separate crash switch is on for a new install and a 0.8.5 upgrade, and remains off after disabling it and relaunching. No previous reports should leave the Mac. Run `bash native/scripts/test-crash-reports.sh` with synthetic files and a fake receiver. For release QA use a controlled failure with synthetic data and a test endpoint. Confirm background delivery after restart, one event across retries, and no new report from a disabled period. Compare the reported binary UUID with `dwarfdump --uuid` on the matching release debug symbols before looking up code offsets.

## Dashboard launch and reopen

Run `bash native/scripts/test-dashboard-window.sh` on a Mac with an active desktop. The isolated test app verifies that one dashboard becomes visible and receives keyboard focus, with and without a Dock icon.

- Start a manual update, accept the available version and wait for the download. Check that installation and relaunch happen without a second confirmation, and that the new version's dashboard comes to the front.
- Repeat a manual update during active dictation or a meeting. Check that the update waits for the activity to finish, then installs and relaunches without another click. Repeat with automatic updates disabled and outside the evening window.
- Switch to Settings, hide or minimize the app and reopen it from Finder or the Dock. Check that Settings is still selected and that typing goes to the reopened window. Close it and reopen it again.
- Check that first run shows setup, completing setup shows Home and login starts the listener quietly. An unattended update while another app is active should also stay in the background.

## Context-aware rewrite — v0.6.7 release qualification

Automated development evidence is in `native/CONTEXT_REWRITE_VALIDATION.md` and `native/REWRITE_BLOCKER_VALIDATION.md` (including the final-review follow-up). Do not equate an unsigned build or synthetic contracts with installed, signed-app QA. Record signed artifact and device outcomes separately before publishing the appcast.

Release blockers:
- Physical Say-anything onboarding must still be verified with a real microphone. The actual controller/onboarding-code harness proves that recognized, undelivered speech advances the preview without marking completion, but does not prove acoustic capture or full-window timing.
- Accepted-start field capture now restores stable-field auto-paste. Event callback captures PID/bundle only; AX capture happens before audio and matches the event app. Release and final checks fail closed. Document/accept the residual same-app keydown-to-start field race; this is not event-time field proof.
- Exercise Discord, Slack, Notes, a verified native AI app, browsers/manual overrides, unknown apps, denied AX, secure/noneditable fields, Fn-down-to-main switching, retries, overlapping takes/model swaps and clipboard changes in an isolated real-Mac fixture. The isolated real-Mac fixture passed actual insertion, clipboard restoration, changed fields and secure fields; deterministic tests cover denied/unverifiable boundaries. This is not app-by-app or physical microphone QA.
- Verify History Copy, blocked paste recovery, Off controls, unavailable local-model selection, VoiceOver and light/dark layout. Check automatic install and manual relaunch with 100 missed pastes. Neither should ask to review results. Failed Copy preservation is tested at the injected clipboard boundary; real multi-format clipboard/provider failures remain device QA. The named production mode menu was exercised after activating an already-running Brave browser in an isolated QA app; installed status-menu behavior and Safari/Chrome still need qualification. Never type into customer fields during QA.
- Re-run and manually label at least 50 synthetic dictations in both modes against actual local generation. Reject answers, invented facts and reversed corrections; report unchanged output and fallback rates, not merely “no crashes.” Local rewrite remains experimental until useful fidelity is demonstrated.
- Evaluate changed cloud/Ollama prompts against the same corpus only under an explicitly authorized existing budget. No cloud generation was authorized for this implementation.
- Continue app-by-app testing of start-bound auto-paste, including permission loss, empty and non-text clipboard restoration, user copy during the restoration wait (two seconds across apps), and delayed consumption after that wait. Report only “paste dispatched,” never confirmed insertion.

Browser origin AND composer detection and consent UX remain separate future work. Version fields are coordinated in the release PR; signing/notarization, installed-app QA, and Sparkle publication are separate gates, not consequences of a green compile.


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
   - With generated text in a synthetic window, verify **Current field** works before opening Settings, including on upgrades without a saved choice. Confirm one insertion in an editable field and one History entry. Verify NSSecureTextField stays empty. Switching apps or changing fields after release must block paste.
   - Open **Settings → Paste & Clipboard → Paste into**. Choose **Original field only**, relaunch and confirm changed, unverifiable and secure fields are blocked. On upgrade, confirm saved **Paste at cursor** On maps to **Current field** and Off maps to **Original field only**.
   - Turn off **Paste automatically** and set **Paste last dictation** to Off. Confirm **Paste into** is unavailable. Enable either shortcut and verify the menu works again. Check both modes target the field selected when invoking the shortcut, even with automatic paste off.
   - In a blank Cursor Agent draft, first confirm manual ⌘V works. With the default settings, test a cold launch and rapid pairs. Do not send the draft. Confirm one insertion per take and clipboard restoration. Repeat with a newer user copy and then with explicit Copy enabled. Check History during the clipboard hold and after a blocked paste. Clear a saved test entry during the hold and verify it stays deleted.
9. **Menu-bar squeeze** — on a crowded bar (or a notched laptop), confirm the
   dashboard Home banner appears when the icon is hidden and disappears when
   it's visible again.

## 0.6.17 live dictation

- Fresh install and upgrade start with Meta off. With no key entered, local recording, setup and meetings must make no speech API request.
- Test with generated phrases and an isolated receiver first. Confirm partial corrections replace earlier drafts, no partial is pasted, release sends the final short packet and only one result reaches History. Disconnect and confirm full local recovery. Retry stays on the Mac.
- For a live test use an authorized Meta Model API key and a test audio budget. Verify key checking sends no audio, automatic language detection, optional English/Hindi hints, ending a take online and offline, and switching to local mode during a take. Measure release to paste separately from optional text cleanup.
- Never dictate real secrets. A password field does not prevent streaming an enabled take to Meta.

## Paste last dictation

Use generated text and an isolated destination. Leave automatic Copy off. Copy a sample with formatting, dictate, then choose a different field and press the configured shortcut. Check that only the final text is dispatched once, ⌘V still pastes the original sample and History records one entry. Repeat for both shortcuts. With Off, confirm the receiving app handles its normal shortcut. Delete the test entry in History and confirm it cannot be pasted again. Verify a new copy during the clipboard wait wins.

## Browser and cross-app paste qualification

1. In an empty local rich-text editor and a plain text area in Chrome, test normal input, a slow reader and a blocked paste. Repeat in another browser and a native editor. Check the actual field independently of any sent status. Never type into customer documents.
2. Turn Copy on and test Paste last dictation with a clipboard manager that reads immediately and an editor that reads after 650 ms. Confirm one insertion per command, the previous clipboard restored after two seconds and any newer copy preserved. Check rapid pairs and Paste last dictation.
3. With no clipboard manager and no editor read, verify the unconfirmed outcome. A third-party read may hide a miss. Confirm manual reporting can flag a missed paste even without a technical trace. Test opted-out and private dictations without sending live test reports.

## ChatGPT / Codex paste qualification

Run `bash native/scripts/test-delivery-contracts.sh` for the isolated timing and focus tests. Then use the signed candidate on the affected Mac with a fresh, empty test draft. Never send the draft. Record app versions, macOS, the HUD outcome and pass counts only. Keep dictation, clipboard and conversation contents out of diagnostics.

1. With Copy off and Paste automatically on, copy a formatted sample. Dictate unique short phrases in native and browser editors in both field modes. Check the clipboard stays unchanged throughout. For unsupported editors, verify one recoverable History entry and no claim of insertion. With Copy on, repeat in busy editors and in rapid pairs and verify each successful paste appears exactly once.
2. Check a newer copy survives. Switch fields or apps before release and during processing. Confirm no paste reaches the new field, and the finished transcript is in History immediately. Return to the exact editor before 25 seconds and verify one insertion and one History row. Repeat after 25 seconds, with a new dictation, and after manually copying the waiting transcript from History. Confirm the earlier result stays in History and does not paste automatically.
3. Repeat with Current field, Paste last dictation and private dictation separately. In ChatGPT for Mac, Discord, Slack, Claude, Chrome, Brave and Edge, both modes must block a change of field or window. In other apps, Current field can follow a change of field in the same app until release. Confirm the captured field remains required while the result is pending. Confirm private failures never add History or offer a saved copy. Restore the test settings afterward.
4. In a fresh ChatGPT Mac draft, verify a unique single-line sample with emoji and a rapid pair against the actual composer. The caret and inserted range must match each sample exactly once. With Copy off, a multiline sample must emit no keyboard events and may use one literal replacement in a compatible writable text area. Unconfirmed ordinary delivery must show **Check paste**. Confirm **Copy** keeps the warning after relaunch without creating a duplicate row.
5. In a blank Discord draft, check the first insertion with the caret before and after the invisible placeholder. Append a second sample and verify the exact text and caret. Undo only the test text and never send. Confirm a real two-character draft with the caret between characters keeps both characters.
6. In a fresh browser session without special accessibility flags, check the first dictation into a plain input, search, textarea, contenteditable editor and iframe. Repeat in a WebKit app with an unfamiliar bundle identifier. Verify actual text after two consecutive inputs, unchanged clipboard with Copy off, and no input into password or read-only fields.

## Microphone startup and device changes

Run `python3 native/Tests/audio_capture_start_contract.py` for simulated tap exceptions, invalid routes, cleanup and bounded retry. On a signed Mac build, use a blank local document and a synthetic phrase. Start several short holds, switch the default input between the built-in mic and a headset, and disconnect the headset just before pressing the hotkey. Confirm the app stays running, either captures or shows the microphone error, and works on the next hold with a valid input. Repeat meeting startup with a spare test recording. Verify the microphone indicator goes out on release and no audio crosses into the next take.
