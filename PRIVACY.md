# Privacy

## Context-aware rewriting and clipboard delivery (native; includes unreleased changes)

Off remains raw and makes no rewrite request. The optional Apple Foundation Models provider runs on-device only after selection and an availability check. It uses one fresh tool-free session per take. Choosing this rewrite provider does not grant permissions, enable Apple Intelligence or download an Apple model. Other providers remain opt-in under the user's existing configuration.

Routing uses the app’s bundle identifier. The hotkey captures the app’s identity, process ID and clipboard change count. OpenVoiceFlow does not inspect the website, page, conversation, selected text or field contents to choose a destination. Manual mode names the captured app, including the last active app when OpenVoiceFlow is in front, and applies across that app’s windows and tabs.

**Settings → Paste & Clipboard → Paste into** applies across apps. OpenVoiceFlow keeps the old **Paste at cursor** choice. On maps to **Current field** and Off maps to **Original field only**. With no saved choice, the default changed from **Original field only** in 0.8.4 to **Current field** in 0.8.5.

- **Current field** uses the field selected in the original app when you release the hotkey. Keep it selected until your words appear. For extra protection, Discord, Slack, ChatGPT for Mac, Claude, Chrome (including Canary), Brave and Edge require the original field in both modes. Known password and read-only fields are skipped.
- **Original field only** requires the original editable field. In this mode and inside OpenVoiceFlow itself, Accessibility checks window and field identity, role, editability and enabled status at recording start, release and delivery. A changed, secure, read-only or unverifiable field blocks automatic paste.

The input method depends on the editor’s capabilities. If a newly opened app does not report a focused field, OpenVoiceFlow can ask for the app’s Accessibility role and briefly recheck the same window. It does not request access to individual websites. With Copy off it sends one Unicode input to the active app for a compatible single line. Multiline text requires a writable text area and uses direct replacement, never a Return key. Keyboard monitoring software may observe synthetic input.

With Copy on, if an app explicitly does not support identifying the focused control, Current field may send ⌘V to the same active window. An unidentified control could be a password field. Private dictation and Original field only require an identified editor. A timeout or missing focus does not authorize a window paste.

With either Copy choice, OpenVoiceFlow checks the caret and expected inserted range locally where available. When a field reports two characters and the caret is between them, it checks for an invisible empty-editor marker before insertion. It does not store or transmit editor content. If insertion cannot be confirmed, OpenVoiceFlow never repeats the input automatically. Focus may still change after the last check.

If automatic insertion fails or cannot be confirmed, non-private History keeps a local reason code with the dictation, even after Copy. This adds no fields to automatic reports.

Turning off **Paste automatically** stops automatic paste in either mode. Non-private dictation still goes to local History and may appear in live previews or go to your selected cleanup provider. Avoid dictating secrets.

**Copy finished dictation to clipboard** is off by default, independent of automatic paste. With Copy off, ordinary delivery, private delivery and Paste last dictation make no clipboard writes. OpenVoiceFlow attempts direct insertion only in compatible editable fields and checks the inserted range without saving or sending the editor’s contents. If the editor can’t accept direct insertion, recover a non-private dictation with History → Copy. An explicit Copy in History still works with the setting off.

Only the visible Settings toggle enables ordinary clipboard retention. A legacy stored `true` cannot enable clipboard retention. The choice is stored locally with a separate opt-in marker. Ordinary settings saves preserve it. If an older build drops the marker, upgrading again resets automatic Copy to off. When enabled, OpenVoiceFlow can leave the final dictation on the clipboard after an eligible paste or when paste is disabled or blocked. A newer user copy, an unreadable clipboard, a failed write or a revoked preference can prevent retention. Other apps and clipboard managers may retain copied text.

**Paste last dictation** is an optional shortcut under **Settings → Paste & Clipboard**. Choose ⌘⇧V, ⌃⌥V or Off (the default). While listening, OpenVoiceFlow handles the selected combination across apps. This can replace Paste Without Formatting. Ordinary ⌘V stays available. Click the desired field and press the shortcut to send the latest finished text again. The receiving app can refuse paste. No new transcription or cleanup request is made. A previously undelivered result counts once when sent. Repeating it creates no additional History entries. The shortcut uses only the current session result. Starting another take, editing or deleting the entry, clearing History or quitting makes the earlier result unavailable.

The shortcut uses your **Paste into** choice for the app and field active when you press it, even with **Paste automatically** off. It uses the clipboard temporarily only when Copy is on, and restores the previous clipboard when possible. A newer copy wins. Clipboard managers may retain the text.

**Live previews** use short, overlapping audio from the current recording. Parakeet and Whisper run previews locally. They can change as you speak. Only the final dictation is sent for paste. Turn off Show words as you speak to hide previews. Private dictation skips them.

**Local History (from 0.8.2)** saves each finished non-private dictation once, including when paste and copy are off, blocked or unsuccessful. This includes speech intended for secure fields. Open History to copy, edit or delete a saved entry. Avoid dictating secrets. Updates do not ask you to review results. Interrupted raw transcripts are available in a collapsed section of History for this session only, unless you explicitly copy them into History. They disappear on quit or relaunch. Private dictation is excluded.

History includes word and app totals. A missed paste is marked in its existing entry so a later successful Copy or shortcut paste counts once, even after an update. A failed delivery alone does not count as a successful Copy or paste dispatch or initiate a usage sync.

With Copy on, OpenVoiceFlow sends ⌘V immediately and gives editors **two seconds** to read a temporary paste for private dictation or Paste last dictation. Cancelling after dispatch keeps the wait intact while Copy is still on. A second paste may wait for the first to finish. During those two seconds other apps can read the dictation, and pressing ⌘V elsewhere can paste it there. OpenVoiceFlow restores the previous clipboard only if it still owns the temporary copy. A newer copy wins.

For an allowed temporary paste, OpenVoiceFlow offers clipboard text on demand. If no request arrives, the app flags the paste as unconfirmed and offers History recovery for ordinary dictation. It does not count an unread paste as delivered. Any app, including a clipboard manager, can request the text. OpenVoiceFlow cannot identify the reader or confirm insertion from a clipboard read. It never retries ⌘V automatically. An editor that reads after restoration may still receive the previous clipboard. Focus can also change between keydown and recording start or after the final check.

Onboarding uses a separate in-memory recognized-text preview, cleared for each take/retry/cancellation; recognition alone does not record history, mark completion or trigger usage sync. Explicit Copy snapshots existing clipboard representations and restores them on an owned write failure; incomplete snapshots are refused rather than cleared.

Transcripts and profile/dictionary/snippet hints are untrusted user-message data, never high-priority instructions. Selected cloud providers receive that data, but never destination identity or screen content. Ollama's system/prompt separation is best-effort, not a security guarantee. Errors/fallback reasons contain no transcript text. No new telemetry or external service is added; existing aggregate-analytics settings are not changed by this work.


OpenVoiceFlow is a native macOS app that runs on your Mac. We wrote this document to be readable in one sitting: no legalese, no "we may collect" clauses that turn out to mean everything. If anything below is unclear or wrong, open a GitHub Discussion and we'll fix it.

This policy applies to the native OpenVoiceFlow macOS app (`v0.4.0` and later, including the current `v0.8.x` line). For the older Python CLI (`v0.3.x` and earlier), check `git log PRIVACY.md` or the corresponding tagged release.

Privacy behavior and licensing are separate. OpenVoiceFlow is free and open
source under the [GNU Affero General Public License v3.0](LICENSE), for any
use including organizational use. Distributed derivatives and modified network
versions must publish complete corresponding source under the same license.
See [LICENSING.md](LICENSING.md).

---

## 1. TL;DR

- **First setup can start a download before you click.** On eligible Apple silicon Macs, the welcome screen automatically starts downloading NVIDIA Parakeet V3 (about 2.5 GB) on a new install. Hugging Face and its download servers see your IP address and the requested files. You can follow progress while granting permissions. Choosing another engine during setup cancels the transfer and removes only files added by this automatic download. Existing files stay in place. Updates keep your saved model choice.
- **Audio stays on your Mac by default.** If you explicitly select **Whistle (Beta)** in Settings, the app separately downloads Cactus's executable and model, then passes audio through a local FIFO to the executable in a network-denied macOS sandbox. Parakeet, Qwen and Tara use a bundled local worker and in-memory pipes. Local recognition does not upload audio. Audio can remain briefly in memory for the app’s Retry action. It is not saved as a recording.
- **Private dictation** is optional and runs only local recognition. It skips cleanup, History, corrections, usage and dictation-error reporting for that take, session metrics, Retry and Paste last dictation. It requires automatic paste. Delivery can temporarily use the system clipboard only when Copy is on. Clipboard managers and the destination may keep a copy. No private result is available for recovery if delivery fails.
- **OpenRouter speech is optional and off by default.** Check your own speech key without audio to enable sending the complete recording to OpenRouter after release. This includes speech in password fields. Avoid dictating secrets. The speech key and consent are separate from text cleanup. Switching providers turns off the old connection. Switching cannot recall audio already sent.
- **Live dictation with Meta is optional and off by default.** Choosing **Check key and enable Meta** sends your key to Meta for an audio-free check. After success, the key is stored in Keychain and this Mac remembers your consent. Microphone audio streams directly to Meta while the hotkey is held, including for short or cancelled takes and in password fields. Avoid dictating secrets. Turning it off stops further streaming but cannot recall audio already sent. You can remove the saved key separately.
- **Cleanup is Off by default.** Out of the box, OpenVoiceFlow pastes the raw on-device transcript with no rewrite request. You have to choose a provider yourself. Model downloads, signed updates, and opt-out aggregate usage sharing are separate network flows.
- **Cloud cleanup is opt-in and bring-your-own-key.** If you choose **OpenRouter** or another cloud provider, the transcript text plus applicable personal context (see below) is sent under your own key. On supported Macs you can instead choose Apple's on-device model, run **Ollama** locally, or leave cleanup **Off**.
- **No accounts or cloud sync.** OpenVoiceFlow has no sign-up and doesn't sync your settings or profile anywhere. It checks for updates through Sparkle (see §3).
- **Since v0.5.7: an opt-out anonymous usage summary, on by default.** Word/time totals, which features you use, your country, and a display name you can change — powering an in-app leaderboard. Never audio, never dictated text, never your dictionary/snippets/profile content. Turn it off in Settings ▸ Privacy + Updates. See §7.
- **Your keys are in the Keychain; your data is on your disk.** API keys are stored in the macOS **Keychain**. Settings, history, and your personal context live locally in the app's **Application Support** folder.

---

## Meetings (v0.6.0)

Meetings are different from ephemeral dictation: choosing Record or Import explicitly saves audio, transcripts and your notes under `~/Library/Application Support/OpenVoiceFlow/Meetings`. These files remain until you delete the meeting; exports are independent copies you control. The private library directory uses mode 0700 and files use mode 0600. They are not additionally encrypted by this app; macOS account security and FileVault apply.

Recording uses the microphone, not system audio, and requires participant agreement. Remote voices heard only through headphones are not captured. Transcription runs during recording using the selected local engine in bounded, disk-backed chunks, then finishes any remaining audio after Stop. Words appear in short batches; a slower model can lag behind recording. Meeting content never enters cloud cleanup, history, or the anonymous usage payload. Model preparation may download weights as described below. Playback, editable personal notes, copy/export, and deletion are explicit user actions. Meeting notes are generated locally and organized into sections using source wording. On macOS 26+ with Apple Intelligence available, an on-device model can select and group supporting sentences; other Macs and model errors use deterministic source-based notes. These are extractive notes, not equivalent abstractive summaries. No meeting content is uploaded. Sharing includes the meeting notes, title and date by default; the full conversation is separate, and private notes require an explicit per-meeting choice. Speaker identification is not included.

## 2. Data inventory

Everything OpenVoiceFlow knows about you lives in one of the rows below.

| Artifact | Where it lives | What it contains | Default state | Goes off the Mac? |
|---|---|---|---|---|
| **Approved corrections** | `local-corrections.json` in app support | Phrase and replacement you approve | Optional | Applied locally after cleanup. Remove in Personalize → Dictionary. Deleting a History entry does not delete a saved rule. |
| **Dictation performance** | Memory only | Provider, timing, words per minute and estimated speech costs | Up to 100 ordinary results this session | Excludes private dictations. |
| **Audio buffers** | RAM while recording, transcribing, or retrying | Your raw microphone audio | Always on (it's how dictation works) | Local by default. Optional Meta live dictation streams audio to Meta. OpenRouter speech optionally uploads the full take after release. Retry uses the full recording locally. |
| **Whistle (Beta) executable and model** | App Application Support, after explicit selection in Settings | A separately downloaded vendor executable and model weights; no dictated audio | Off until selected | **Download only:** the app contacts Hugging Face/CDN for the two files. The sandboxed executable cannot access the network during transcription. The download service sees the request/IP under its own terms. |
| **Cleaned transcripts (Off)** | Nowhere new | The selected local engine's output is pasted directly with no LLM cleanup | **Default** | **No.** No cleanup call is made at all. |
| **Cleaned transcripts (Ollama)** | In transit to `http://localhost:11434` | The transcribed text + your profile / dictionary / snippet context | If you enable Ollama cleanup | **No.** Stays on the Mac (or wherever you point Ollama). |
| **Cleaned transcripts (OpenRouter)** | In transit to `openrouter.ai` | The transcribed text + your profile / dictionary / snippet context | If you enable OpenRouter cleanup | **Yes** — to OpenRouter, under your own key. You contract directly with OpenRouter under its terms. |
| **API keys** | macOS **Keychain** | Your separate speech and cleanup keys | Optional | Sent directly to the matching provider for authentication. Stored in Keychain, never in settings JSON. |
| **Settings** | App **Application Support** folder | Hotkey, model choice, cleanup backend choice, feature toggles | Created on first run | **No.** |
| **Know-Me profile** | App Application Support folder | Your name, occupation, industry, people/tools you mention, communication style | Empty until you complete the **Know Me** interview | **No** — but the profile is injected into every cleanup call, so an enabled cloud backend sees it. |
| **Dictionary** | App Application Support folder | Words and aliases you've added | Empty until you add words | **No** — but added words are injected into cleanup calls, like the profile. |
| **Snippets** | App Application Support folder | Voice triggers and their expansions. May contain signature blocks. | Empty until you add snippets | **No** — but expansions become part of dictated text and follow whatever path you've set for that text. |
| **History / stats** | App Application Support folder | Non-private dictations and counters | Local | History stays on the Mac. Aggregate counters can be shared separately under §7. |
| **Sparkle update check** | In transit to the appcast host | A request for the update feed to see if a newer signed build exists | On by default | **Yes** — an anonymous request for the update manifest. No PII, no key, no user ID. |
| **Anonymous usage summary** | App Application Support folder (device ID + display name), synced to our leaderboard API | Total words, total time back, streak, feature-usage counts, a random device ID, a display name you choose | **On by default** since v0.5.7 — toggle in Settings ▸ Privacy + Updates | **Yes, if the toggle is on.** Never dictated text, snippets, dictionary, or profile content. Country is derived server-side from the request; no IP address is stored. |

### Data flow for a single dictation

1. **Speech.** A local engine processes the audio by default. If enabled, Meta Muse receives live audio or OpenRouter speech receives the full recording after release.
2. **Text.** Local features include exact snippets, approved corrections and optional Smart formatting. Rewriting defaults to Off. Apple’s on-device model and local Ollama run on your Mac. Cloud cleanup sends the transcript and applicable profile, dictionary and snippet context to the selected provider.
3. **Delivery.** Finished non-private dictations go to local History. Automatic paste uses the clipboard only when Copy is on. The destination app and clipboard managers can retain text. Private dictation requires automatic paste, keeps speech local and skips cleanup, History and recovery.

Downloads, Sparkle update checks, anonymous usage sharing, technical crash and dictation reports are separate network activities described below.

---

## 3. Sub-processors — who else sees your data

Our usage and diagnostic reporting services receive the limited data described below. If you enable a cloud speech or cleanup provider, the app sends requests directly to that provider under its terms.

The third parties your install can talk to:

- **Meta Muse Voice Transcribe** (`api.meta.ai`) — only after you enable it. Meta receives your API key, hotkey audio and optional English/Hindi hints. The speech request excludes your profile, snippets, dictionary, screen, clipboard and destination. Meta processes the audio under your [Model API account](https://dev.meta.ai/docs/speech-to-text). [Pricing](https://dev.meta.ai/docs/pricing-rate-limits) applies. [Zero data retention](https://dev.meta.ai/help/policies-and-privacy/zero-data-retention) is not automatic. If the stream fails, the app transcribes locally. A separately selected cleanup provider may still receive the resulting text. Meetings are never sent to Meta.
- **OpenRouter speech** (`openrouter.ai/api/v1/audio/transcriptions`) — when enabled, receives your speech key and full recording for [Meta Muse Voice Transcribe](https://openrouter.ai/meta/muse-voice-transcribe-1.0/) under your account. Provider pricing and data policies apply. The speech request excludes profile, clipboard, dictionary and destination. Meetings and Retry stay local.
- **OpenRouter** (`openrouter.ai`) — the recommended cloud gateway. **Only if** you enable OpenRouter cleanup, it receives your transcript plus your profile / dictionary / snippet context every time you dictate. One OpenRouter key reaches any model it hosts (you pick the model in the app). Governed by OpenRouter's terms.
- **Other cloud providers** — you can also point cleanup directly at Anthropic, OpenAI, or Groq instead of OpenRouter. Whichever provider you select is the one that receives your transcript + context, under your own API key. OpenRouter is the recommended path.
- **Ollama** (`http://localhost:11434` by default) — runs on your machine. No third party.
- **Off** — no cleanup call. The raw transcript from your selected speech engine is pasted without cleanup.
- **Parakeet, Qwen and Tara** use verified model files from Hugging Face and its content delivery network. Only Parakeet can start downloading automatically on the welcome screen (§5). Qwen and Tara download only when you choose to prepare them. The download servers see your IP address and the requested model files, even if you later cancel. Requests contain no audio or transcript. The app stores these models under `~/Library/Application Support/OpenVoiceFlow/LocalModels/` and exchanges audio and text with its bundled worker locally.
- **WhisperKit model download** (`huggingface.co`) — used during first-run onboarding or when you switch WhisperKit models. No account required; the request does not include dictated content.
- **Whistle (Beta) executable and weights download** (`huggingface.co` and its CDN) — only after you explicitly select Whistle in Settings. The app pins and verifies both files before running the vendor CLI. The download request exposes your IP address to the download host, but carries no dictated audio/text or app account. During transcription the CLI runs in a macOS sandbox that denies network, file writes, and unrelated user-file reads; the vendor's normal telemetry cannot send while confined. The native engine source is not public, so this sandbox and local tests are behavioral protections, not a full source audit.
- **Sparkle updates** — the app checks a signed appcast for newer builds and can download and install them in place. The request is anonymous (no auth, no key, no user ID); updates are Developer-ID-signed and verified before install.
- **Automatic crash reports** go to `openvoiceflow.com/api/analytics/crash`. Builds through 0.8.5 have no reporter. Starting with 0.8.6, **Send crash reports automatically** defaults to on for new installs and upgrades. Turn it off under Settings → Privacy + Updates. This cancels pending uploads and skips crashes from disabled periods, even after you turn it back on.
- After launch and every 15 minutes while running, the app checks recent OpenVoiceFlow and LocalSpeech `.ips` files in your user DiagnosticReports folder. Only fatal reports from the current enabled period, at most seven days old, qualify. If macOS has no accessible report, nothing is sent. Offline submissions can retry during this period.
- A summary contains the app or helper name, available software versions, binary build UUID, exception and signal categories, subsystem, up to 12 relative code offsets and a hash of a random per-crash ID for duplicate prevention. The server records receipt time. These records have no installation ID or leaderboard link. The daily cleanup removes records older than 30 days. The setting and recent delivery receipts live in local app preferences. Turning it off leaves Apple's reports on your Mac and does not retract summaries already sent.
- **Automatic dictation error reports (since 0.8.10)** go to `openvoiceflow.com/api/analytics/diagnostics`. **Send dictation error reports automatically** in Settings → Privacy + Updates starts on for new installs and upgrades unless the existing crash or usage sharing choice is off. The switch is independent afterward. Private dictation is excluded. Turning it off cancels pending uploads and clears the offline queue. No automatic reports are created while it is off.
- Reports describe detectable microphone, speech recognition, cleanup, paste and History errors. They contain app version/build, macOS version, architecture, fixed stage/outcome categories, a recognized destination app category or “other,” selected speech model category, speech/cleanup provider category, durations and paste/copy settings. No raw errors, app or window titles, sites, field values, audio, transcripts, clipboard data, keys, file paths or device/leaderboard identifiers are included. A random report ID prevents duplicates. A paste command being sent does not establish that the destination inserted it. Unusually slow recognition is reported as still running.
- Up to 12 recent non-private technical steps are held in memory for the explicit Report a problem form. For failures, a bounded technical sequence from the current take can be sent automatically. Repeated equal failure categories are suppressed for a minute. Up to 30 pending automatic reports can be kept in local preferences and retried for seven days. Private dictation clears the session diagnostic list and pauses automatic uploads. Server records are retained for 30 days.
- **Manual problem reports** are submitted directly from History → Report a problem or Feedback → Bug. Since 0.8.11, the dashboard sidebar also has a Report a problem link above the update controls. You can include a description, optional reply email and optional recent technical details, including a paste dispatched result. Version 0.8.14 adds an optional **My dictation didn’t paste** checkbox. You can send this flag alone, with no technical steps or message. The form sends these only when you press Send and shows a receipt when accepted. Avoid entering sensitive content in the description. The server retains these reports for 30 days, separately from leaderboard data. Other Feedback categories open your email app.
- Version 0.8.14 counts nonempty transcriptions, paste commands (including repeats) and commands for which no temporary clipboard read was observed under the existing anonymous usage setting. Unread pastes are a subset of commands sent. A completed dictation can include an explicit Copy. These totals cannot establish that an editor inserted text. Private dictation is excluded.
- **OpenVoiceFlow's usage and leaderboard API** (`openvoiceflow.com/api/...`) — **only if** "Share anonymous usage & leaderboard rank" is on (Settings ▸ Privacy + Updates, on by default since v0.5.7). Receives a device ID, a display name you choose, and aggregate counters — see §7 for the exact fields and how to turn it off.

Both cloud dictation and cleanup are **Off by default**. If you select a cloud cleanup provider, it receives the transcript and applicable context separately from the speech engine. The aggregate usage summary never contains dictated content.

---

## 4. Permissions you grant macOS

OpenVoiceFlow asks macOS for these privileges. You grant them in **System Settings → Privacy & Security**, and you can revoke them at any time.

- **Microphone** — to capture audio while you hold the hotkey. Required for dictation.
- **Accessibility** — to check focused fields, insert and verify text, and send ⌘V when clipboard use is enabled. Optional VS Code preparation uses this existing permission; it grants no new permission. Preparation reads only app identity and requests VS Code's accessibility tree, not screen or field contents.
- **Input Monitoring** — to detect the global push-to-talk hotkey in every app.

**Prepare VS Code accessibility** is an explicit opt-in, off for new and existing installs unless you enable it under **Settings → Paste & Clipboard → Advanced paste options**. It runs only while **Paste automatically** is also on and Accessibility permission is already granted. It requests preparation only for the frontmost stable VS Code app (`com.microsoft.VSCode`), at most once per process during an OpenVoiceFlow session. It adds no field-content or clipboard reads. VS Code may expose its accessibility tree to assistive software and use more resources until VS Code exits. Turning either setting off cancels queued preparation; an already-committed request may finish. OpenVoiceFlow never turns the tree off, because other assistive software may rely on it. Preparation only helps with **Original field only**. It leaves the selected paste mode unchanged.

---

## 5. Defaults you can change

You can change these defaults in the app.

| Setting | Default | What it controls |
|---|---|---|
| **Speech engine** | **On this Mac** | The automatic Parakeet V3 download requires a new installation on Apple silicon, the local speech helper, a supported language, mixed English and Hindi turned off, and at least 6 GB free. Otherwise new installs suggest Whisper Turbo or Small and wait for your choice. You can also select full Large v3, Qwen, Tara or Whistle (Beta) on compatible Macs. Switching back to WhisperKit remains available. |
| **Cleanup backend** | **Off** | Skip rewriting, use on-device Apple or local Ollama, or send transcript text and applicable context to a cloud provider you choose. |
| **Spelling corrections** | Approve individually | Edit a result in History and approve a suggested replacement. Manage local rules under Personalize → Dictionary. |
| **Paste automatically** | **on** | Delivers the ready dictation in the original app through direct insertion or clipboard paste, depending on Copy. |
| **Paste into** | **Current field** | Keep the field selected after release. Known password fields are skipped. With Copy on, an unidentified control could still be a password field. Choose **Original field only** to require the same verified editable field. |
| **Paste last dictation** | **off** | Registers the selected shortcut while listening. Sends the latest session result. Uses the clipboard temporarily only when Copy is on. |
| **Copy finished dictation to clipboard** | **off** | Allows clipboard use and leaves an ordinary result available to paste. When off, automatic delivery leaves the clipboard untouched. Use History for manual Copy. |
| **OpenRouter speech** | **off** | Enable separately with your own OpenRouter key to send the full recording after release. |
| **Meta live dictation** | **off** | Enable with your own Meta Model API key to send live microphone audio to Meta. |
| **Prepare VS Code accessibility** | **off** | With automatic paste and existing Accessibility permission, prepare VS Code's accessibility tree. Resource use may remain higher until VS Code exits; turning this off stops queued preparation, not an already-enabled tree. |
| **Smart formatting** | off | Formats lists, dates, spoken email addresses and digits locally. |
| **Send crash reports automatically** | on | Since 0.8.6, sends limited technical summaries as described in §3. |
| **Send dictation error reports automatically** | on, unless crash or usage sharing was off at first setup | Since 0.8.10, sends content-free technical reports described in §3. |
| **Update check (Sparkle)** | on | Checks the signed appcast for a newer build. |

Because both cloud speech options and cleanup ship **Off**, a fresh install sends no dictation content over the network. Baseline requests include the Parakeet download on eligible new installations, Sparkle update checks and, when enabled, crash and dictation error summaries (§3) and aggregate usage (§7). Choosing Whistle (Beta) in Settings adds a one-time download of the executable and model. That request carries no audio or transcript. If you enable a cloud cleanup provider, transcript text and context are sent to that provider under your own key.

---

## 6. What the app doesn't do

- **Usage sharing never includes dictation audio or text.** Optional Meta live dictation or OpenRouter speech can send microphone audio off the Mac. Cleanup processes text locally unless you explicitly enable a cloud cleanup provider; in that case the provider receives transcript and context as described in §3. The anonymous usage summary (§7) contains aggregate counts only.
- **No raw crash or dictation logs.** Automatic summaries exclude audio, dictation, clipboard contents, file paths, error messages, memory contents, usernames and device IDs.
- **No shared keys.** OpenVoiceFlow ships with no embedded API keys. You bring your own, and it lives in your Keychain.
- **No cloud sync of settings or profile.** Those stay local regardless of the usage-sharing toggle.
- **No accounts.** There is no sign-up, no login, no email collected. The usage summary's device ID identifies one app installation, not a person; installations are never merged by nickname.
- **No third-party analytics or tracking SDKs** inside the app. The usage summary goes to our own API, described in §7 — not a third party.

Anything you've already sent to OpenRouter lives by that provider's retention policy — delete it through their account or API.

---

## 7. App analytics & the website

**In-app usage summary & leaderboard (since v0.5.7).** With "Share anonymous usage & leaderboard rank" on in Settings ▸ Privacy + Updates — **on by default** — the app periodically sends:

- A random device ID generated for this installation, and a display name you choose (shown to other users on the leaderboard). There is no account: installations remain separate even when they use the same nickname, so three computers produce three independent leaderboard rows.
- Aggregate counters: total words dictated, total time back, streak, and which features are on (cleanup enabled, snippet/dictionary counts, whether you've completed Know Me) — counts only, never content.
- **Which parts of the app get used (since v0.5.22).** Counters for the screens you open (Home, History, Personalize and its tabs, Settings, Leaderboard) and the features you press (finished a dictation, added a dictionary word or snippet, started the Know Me interview, changed the cleanup backend, checked for updates, opened Feedback, and so on). Each is a fixed name and a running total — `pane.history`, 12 — and nothing else. There are no timestamps and no ordering, so these cannot reconstruct a session or show what you did when; they answer "does anyone use this feature", not "what did you do today". The names are a closed list compiled into the app ([`UsageCounters.swift`](native/Sources/OpenVoiceFlow/UsageCounters.swift)), and the server discards any name that isn't already on its matching list, so no text you type or dictate can end up here even if something went wrong.
- **What’s new and tips (since v0.8.1).** While sharing is on and private dictation is off, the app counts displays and responses to the Parakeet offer, completed and failed switches from the offer, and interactions with the bell, updates, tips and their buttons. Only totals are shared. Read status and the decision to show the offer once stay on this Mac. Turning sharing back on does not add interactions from the time it was off.
- Your country, derived server-side from the request at the moment it arrives. We do not log or store your IP address.

This never includes dictated text, snippets, dictionary entries, Know-Me profile content, or anything from the cleanup path. Aggregate totals sync periodically during active dictation. Opening Leaderboard sends the same aggregate snapshot before fetching standings, so saved local totals can restore that installation's row. Changing a nickname also sends the snapshot once when you press Return or leave the field; individual keystrokes are not uploaded. Turn the toggle off and every one of these requests stops immediately — nothing queues up to send later; if the Mac cannot save the choice, the app warns that it may not survive a restart, so restore write access and retry before quitting. When the app folder cannot be written but its parent can, a separate `OpenVoiceFlow-analytics-opt-out` file beside the `OpenVoiceFlow` folder preserves the OFF choice; include that file in a local backup or transfer, because older builds ignore it. The usage counters keep counting locally so Home still works, they just stop leaving your Mac. "Delete my leaderboard data" asks for confirmation. While deletion is unconfirmed, aggregate uploads pause. After the server confirms deletion, the app resets usage counters and keeps a local record of prior daily totals and feature counts to exclude them from future uploads. Your local History is unchanged. Sharing stays at your chosen setting. Turn it off to keep your entry from returning. The leaderboard itself does not disclose how many people use OpenVoiceFlow in total.

**Product interaction counts (official signed releases).** With usage sharing on, the app sends a temporary batch identifier, the software version, and fixed counts of actions such as opening the app, completing onboarding, using dictation, History, meetings, personalization, or changing a setting. A short-lived random session identifier can accompany batches for permitted Google Analytics reporting. We derive country from the request; the first-party product event table stores neither the session identifier nor the leaderboard installation ID and deletes the batches after 90 days. Reports use reception time and contain no text, audio, filenames, search queries, settings values, or destination content. Private dictation is excluded. Turning usage sharing off discards unsent product events. Source/community builds exclude these additional reports.

**Optional Google Analytics.** OpenVoiceFlow may send the permitted website and app product events from our server to Google Analytics via its Measurement Protocol. The default choice is Automatic (US only), based on country derived at the server. Other countries require an affirmative choice. Choose Allow or Don't share in the app's Privacy settings or the website privacy preferences. Website browser privacy signals override this choice. Google's reporting receives a short-lived pseudonymous session identifier and event categories, counts, software version or public page path and acquisition category, and coarse country. Neither the Google Analytics SDK nor web analytics cookies are used for this integration; advertising use is disabled. We do not send leaderboard IDs, referral codes, campaign recipient tokens, or private content to Google. Google session counts are not unique people or long-term app installations. See [Google Analytics privacy information](https://support.google.com/analytics/answer/6004245).

**Rating the app (since v0.5.27).** Every so often — after a couple of weeks of use, and then no more than once a season — a small card in the corner of the dashboard asks how OpenVoiceFlow is treating you: one to five stars, and an optional comment. Nothing is sent until you press **Send**; dismissing the card sends nothing and snoozes it. What goes out is the star rating, your comment as you typed it (capped at 1,000 characters; the one free-text field the app ever uploads), the app version, and your country derived server-side from the request. While "Share anonymous usage & leaderboard rank" is on, the same anonymous device ID as the leaderboard rides along so we can read a rating next to that installation's version and usage counters; with it off, the rating arrives with no device ID at all. Ratings and comments are read only by the maintainers, never shown publicly, and never include dictated text, snippets, dictionary entries, or Know-Me profile content — only what you chose to write in the box. "Delete my leaderboard data" also removes the ratings tied to that device ID.

**Sharing OpenVoiceFlow.** The Share option builds a link out of the same device ID and rides the same toggle as the leaderboard above — off, no shareable link. The link also carries a signature the server generates for that device ID, so nobody can mint a working link in someone else's name. Opening a shared link records a `referral_click` website event (see below); it carries the sharer's device ID as its target and is retained, deleted, and Global-Privacy-Control/Do-Not-Track-gated the same as every other first-party website event. If the app is installed afterward, it checks the general macOS pasteboard on first launch for a short marker string the download page writes there when the Download button is clicked — a disk image has no install-time hook to pass a parameter through any other way. A completed check is recorded locally so later launches do not read the pasteboard again; if saving a valid attribution marker fails, it may retry on a later launch while the marker remains. If a validly signed code is found, the next analytics sync reports "this install came from that device ID" so the sharer's referral stats reflect it; the app does not inspect, store, or transmit anything else found there. A device can only ever be credited once, to the first code it reports, and never to itself. Referral stats (link clicks and install count) are visible in-app only for the device's own code — there is no way to look up anyone else's.

**The website and outreach.** The download site (`openvoiceflow.com`) separately uses **Vercel Analytics** and **Vercel Speed Insights** for anonymous page views, aggregated visitor/referrer/geography trends, and performance — no advertising cookies or cross-site profile. Its interactive marketing, documentation, blog, download, and privacy pages also send a minimized first-party event to our own API for each page view and a fixed set of meaningful actions (downloads, install-guide and navigation links, calls to action, GitHub links, demo plays, footer links, checksum copies, and release-note or FAQ opens). Minimal release-note embeds opened inside the app updater do not load this first-party analytics script and are excluded from those page totals. Each collected event contains only the page path without query parameters, an allow-listed action/target, the acquisition category, a random visit ID that rotates after 30 minutes of inactivity, and coarse city/region/country derived by Vercel when available. Tagged outreach links may also carry short, opaque campaign and recipient tokens so campaign visits and downloads can be counted; these pseudonymous per-recipient tokens never contain a person's name or email address and are removed from the visible URL after capture. Outreach emails may load a one-pixel image to record an **open detected** event and may use a first-party redirect for the OpenVoiceFlow site and named demo links. An open detected is not proof that a person read the message: an email image proxy or privacy preload can create it, and blocked images can suppress it. Email signals store no location, IP address, device fingerprint, message content, or arbitrary destination. Global Privacy Control and Do Not Track disable first-party email signals when the email client forwards those preferences; links still work when tracking is skipped. We do not request device location, store an IP address, retain typed text or form values, record raw click coordinates, or keep a persistent cross-visit browser ID. Global Privacy Control and Do Not Track disable these first-party events, including outreach attribution. Raw first-party website and outreach events, including any outreach tokens, are deleted after 90 days. This is independent of the in-app usage summary above. Vercel's analytics privacy notice: <https://vercel.com/docs/analytics/privacy-policy>.

---

## 8. GDPR posture

OpenVoiceFlow is a **bring-your-own-key (BYOK), self-managed, personal-productivity tool**. Practically:

- **OpenVoiceFlow is not a controller or processor of your dictation data** under GDPR — we have no copy of anything you dictate, store, or configure.
- **We are a controller for the minimized analytics that reach us: the app usage summary and website events in §7.** App data is pseudonymous (a random device ID, not an account) and deliberately minimized; its Settings control and delete action are described above. Website events use a visit-scoped ID that expires after 30 minutes of inactivity rather than a persistent browser identifier, honor Global Privacy Control / Do Not Track, and are deleted after 90 days. Neither system stores IP addresses, dictated content, typed text, form values, or raw click coordinates.
- **You are the controller** of the data on your Mac. You decide whether to fill out the Know Me interview and whether to enable cloud cleanup.
- **If you enable OpenRouter cleanup, OpenRouter is an independent controller / processor** for the text you send it. If you need a Data Processing Addendum (DPA), Standard Contractual Clauses, or any other GDPR paperwork, you negotiate that **directly with OpenRouter** under your own account. OpenVoiceFlow cannot sign a DPA on their behalf and does not pretend to.
- **EU users:** if your dictations contain personal data and you enable cloud cleanup, you are responsible for the lawful basis and the international-transfer story. The simplest way to take every cloud provider out of the picture is to leave cleanup **Off** or use **Ollama**.
- **Regulated industries (healthcare, legal, financial, government):** OpenVoiceFlow has no SOC 2, no ISO 27001, no HIPAA BAA, and no FedRAMP. Don't use it for regulated data unless you have your own compliance overlay (your own DPA with OpenRouter, your own air-gapped Ollama deployment, your own organizational controls). The AGPL-3.0 permits the use; it does not supply the controls, and nothing here is a substitute for them.

---

## 9. Children's privacy / COPPA

OpenVoiceFlow is not designed for, and not directed to, children under 13. We do not knowingly collect data from anyone (kids included), but we also don't perform any age verification. If a child under 13 is using your Mac and dictating through cloud cleanup, the LLM provider's children's-privacy policy applies, not ours.

---

## 10. Changes to this policy

This file is versioned alongside the code. Material changes get a line in `CHANGELOG.md` under the release that introduces them, and the diff is visible in `git log PRIVACY.md`. There is no email list, no banner, no "we've updated our privacy policy" pop-up — if you want to track changes, watch the repo or read the changelog when you upgrade.

---

## 11. Contact

- **Security issues** (vulnerabilities, exposed-key bugs, anything that needs a private disclosure channel): see [`SECURITY.md`](SECURITY.md).
- **General privacy questions** (what does this setting do, why does this connection happen, can we add an option for X): open a [GitHub Discussion](https://github.com/shimoverse/openvoiceflow/discussions).
- **Repo:** <https://github.com/shimoverse/openvoiceflow>

If something on this page is wrong, out of date, or doesn't match what the code actually does, that's a bug. Tell us.
