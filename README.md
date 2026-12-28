![OpenVoiceFlow](native/assets/readme-banner.png)

# OpenVoiceFlow

**Blazingly fast Mac dictation with NVIDIA Parakeet V3 on Apple silicon.** Hold a key, watch your words appear as you speak, then release to paste. OpenVoiceFlow is free and open source. Speech stays on your Mac by default.

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)](https://openvoiceflow.com/download.html)
[![License: AGPL v3](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/shimoverse/openvoiceflow?filter=native-v*&label=release)](https://github.com/shimoverse/openvoiceflow/releases)

In [our M3 Pro test](docs/choose-speech-model.md#how-we-measured-parakeet), Parakeet transcribed **7 seconds of synthetic English speech in 89 ms** (median of 11 runs with the model loaded). That measures transcription alone. Open **Home → Dictation performance** for your own wait from key release to text ready, including cleanup.

[Choose a speech model](docs/choose-speech-model.md) · [What’s new](CHANGELOG.md) · [Fix a missed paste](docs/troubleshoot-dictation.md)

## Install

**[Download the DMG](https://openvoiceflow.com/download.html)** — one universal build for Apple silicon and Intel, signed with Developer ID and notarized by Apple. Open the disk image, drag OpenVoiceFlow to Applications and launch it.

**First setup on Apple silicon.** When setup recommends NVIDIA Parakeet V3, the welcome screen automatically starts downloading it from Hugging Face (about 2.5 GB). You can follow progress while granting permissions. Choosing another speech engine during setup cancels the transfer and removes only the Parakeet files added by this automatic download. [What the download shares](PRIVACY.md#3-sub-processors--who-else-sees-your-data)

Requires macOS 14 (Sonoma) or newer. On macOS 12–13, the download page offers a retained legacy build.

## What it does

- **Push-to-talk dictation** — hold your chosen key (default: `fn`), speak, release. By default the app inserts text directly into a compatible field in the same app. Choose **Original field only** for stricter checks. If paste fails, use **History** or the optional Paste last dictation shortcut.
- **Local speech models** — Parakeet supports 25 languages and needs 6 GB free for setup. When Parakeet isn’t recommended, setup suggests Whisper Turbo or Small and waits for your choice. Intel starts with Whisper Small. Updates keep your model. Compare Whisper, Parakeet, Qwen, Tara and Whistle in **Settings → Speech → Compare models**. [See languages and live previews](docs/choose-speech-model.md).
- **Private dictation** — Settings → Dictation keeps the take local and skips cleanup, History, usage and recovery. Use with automatic paste on. Your destination can retain the text. Clipboard managers may retain it when Copy is on.
- **History and corrections** — search, favorite, edit or delete individual results. Approve a suggested correction to use that spelling locally in future dictations. Manage rules in Personalize → Dictionary.
- **Dictation performance** — Home shows how long speech recognition and cleanup took after release, words per minute and estimated speech charges for up to 100 recent results this session.
- **What’s new** in the dashboard bell shows release notes and tips for Paste last dictation, Dictionary and Performance. Open an item to mark it read or clear the count with **Mark all as read**.
- **Settings → Speech → Live dictation** — choose **On this Mac** (default), **Meta Muse · Live** or **OpenRouter · After release**. Optionally enable **English + Hindi** for multilingual Whisper, Qwen or Tara and **Smart formatting** for lists, paragraphs, email addresses, dates and digits.
- **Optional OpenRouter speech** — select OpenRouter, enter your own [OpenRouter key](https://openrouter.ai/keys) and choose **Check key and enable OpenRouter**. This sends the whole recording to [Muse via OpenRouter](https://openrouter.ai/meta/muse-voice-transcribe-1.0/) after release. Charges may apply. Speech access is separate from cleanup. Avoid dictating secrets with either cloud provider.
- **Optional Meta live dictation** — in Settings → Speech → Live dictation, enter your [Meta Model API key](https://dev.meta.ai/) and choose **Check key and enable Meta**. This streams hotkey audio to Meta, including in password fields. [Usage charges](https://dev.meta.ai/docs/pricing-rate-limits) apply. Prefer English and Hindi or let Meta detect languages. Turn it off to use local speech recognition. Meetings and Retry stay local.
- **Live previews** — Parakeet and Whisper can show words while you speak. Qwen and Tara show the result after release. Private dictation skips previews.
- **Meetings** — record your microphone with participants’ permission or import audio. Pause and resume, review source-based notes and play the recording locally. [How meeting notes work](https://openvoiceflow.com/docs/dashboard.html).
- **Leaderboard** — see your rank and time saved, with a one-time welcome on your first rank. Reduce Motion skips the confetti.
- **Optional text rewriting** — Off by default (raw transcript). Explicitly select an on-device Apple model where available, local Ollama, or a cloud provider: OpenRouter, OpenAI, Anthropic, or Groq. Keys live in the macOS Keychain. A selected cloud API receives transcript *text* and relevant personal context, never microphone audio.
- **Personal dictionary, snippets, per-app styles** — teach it names and jargon once; spoken shortcuts expand to full text; casual in Slack, formal in Mail.
- **Auto-updates** — signed Sparkle updates from [openvoiceflow.com](https://openvoiceflow.com), verified with an EdDSA key pinned in the app.

No account or consumer subscription — see [the mission](https://openvoiceflow.com/#mission). Anonymous aggregate usage sharing is on by default and takes one switch to turn off; it never includes dictation text (see [PRIVACY.md](PRIVACY.md) §7).

## Guides & comparisons

[Native macOS user guides](docs/README.md) — troubleshoot permissions and paste, choose a cleanup mode, verify offline dictation, and understand the speech and cleanup privacy settings. These GitHub guides complement the website articles below.

Setup guides and product comparisons live on the OpenVoiceFlow website:

- [Free Wispr Flow alternative for Mac](https://openvoiceflow.com/blog/wispr-flow-alternative.html) — free plans, offline use, and privacy tradeoffs.
- [Offline dictation on Mac](https://openvoiceflow.com/blog/offline-dictation-mac.html) — model setup, local cleanup, and what still needs the internet.
- [Mac dictation software compared](https://openvoiceflow.com/blog/best-dictation-software-mac.html) — options, pricing models, and local versus cloud transcription.

[Browse all articles →](https://openvoiceflow.com/blog/)

## Dictation settings and recovery

### Context-aware rewriting

The native app offers an explicit **On-device (Apple)** rewrite choice on supported macOS 26+ systems with Apple Intelligence available. macOS 14 remains supported; unavailable models leave the prior provider unchanged. Existing **Off** stays Off, labelled “Raw transcript — rewriting off”; changing the rewrite setting does not download a speech model.

AI Prompt rewrites a request, never intentionally answers it. Discord and exact native Claude/ChatGPT-Codex bundle identities use that mode; Slack, Notes, browsers and unknown apps default to Human. Settings and the menu provide manual per-app overrides. The menu names its captured app and bundle ID, discloses when it is the last active app before OpenVoiceFlow, and never treats an unidentified target as a global change. Browsers have **no website detection**: no URL, title, page body, selected text or conversation is read.

### Microphone recovery and diagnostics

Dictation retries once if macOS rejects the microphone connection. If it still fails, the app stays open and shows an error. Automatic crash reporting starts on for new installs and upgrades. You can turn it off separately under **Settings → Privacy + Updates → Send crash reports automatically**. Since 0.8.10, detectable dictation errors can also send technical reports automatically, with their own switch. Use **Report a problem** in the dashboard sidebar (above the update controls) or in **History** to submit an issue directly and optionally include recent technical steps. [See what a report contains](PRIVACY.md).

### Where dictation goes

Open **Settings → Paste & Clipboard → Paste into**. The choice applies across apps, including the Cursor editor. Automatic paste checks that the app where you started dictating is still active.

- **Current field** uses the field selected in the original app when you release the hotkey. Keep it selected until your words appear. For extra protection, Discord, Slack, ChatGPT for Mac, Claude, Chrome (including Canary), Brave and Edge require the original field in both modes. Known password and read-only fields are skipped. With Copy on, a field the app cannot identify might still be a password field. Avoid dictating secrets.
- **Original field only** requires macOS to verify the same editable field when recording starts, when you release the key and when the text is ready. It skips password fields and editors macOS can’t verify.

Updates keep your choice. **Paste at cursor** On becomes **Current field** and Off becomes **Original field only**. Since 0.8.5, new installs and upgrades with no saved choice use **Current field**.

If you see **Ready to copy** or **Check paste** in History, check the editor first. If the text is missing, use **History → Copy**. **Check paste** stays visible after copying because a manual copy cannot confirm the original insertion. Finished non-private dictations appear once in local History even if paste and copy fail. Private dictations have no saved copy.

**Paste last dictation** is an optional shortcut under **Settings → Paste & Clipboard**. Choose ⌘⇧V, ⌃⌥V or Off (default). Click a field in any app and press the shortcut to send your latest result again without repeating transcription or adding a History entry. The shortcut works even when **Paste automatically** is off. It uses your **Paste into** choice for the newly selected field. While listening, OpenVoiceFlow takes over the chosen shortcut, which may replace Paste Without Formatting. Ordinary ⌘V stays available.

**Copy finished dictation to clipboard** is off by default. With it off, automatic paste, private dictation and **Paste last dictation** leave the clipboard untouched. Direct paste requires a compatible editable field. If your editor can’t accept it, use **History → Copy** for non-private dictation.

With Copy on, ordinary dictation can leave a copy on the clipboard. Private dictation and **Paste last dictation** can use it temporarily and restore your previous copy unless you copied something newer. Clipboard managers can retain the text.

### Checking rewrites

If rewriting times out or looks unreliable, the app falls back to the raw transcript. Review important text, especially spoken corrections. Apple’s local rewrite option is experimental. See the [release notes](CHANGELOG.md) and [device checks](native/DEVICE_CHECKS.md).

Run `bash native/scripts/test-rewrite-contracts.sh` and `bash native/scripts/test-delivery-contracts.sh`. See `native/DEVICE_CHECKS.md` for uncompleted device/release gates.

## Build from source

You need a Mac on macOS 14+ with [Xcode 26.5 with the Metal Toolchain](native/README.md) and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
git clone https://github.com/shimoverse/openvoiceflow.git
cd openvoiceflow
bash native/scripts/run-local.sh
```

That generates the Xcode project from `native/project.yml`, builds an ad-hoc-signed debug app, and launches it. (Ad-hoc rather than unsigned, because macOS ties the Accessibility and Input Monitoring grants to a code signature — unsigned, the hotkey silently never fires.) For the signed + notarized release pipeline, see [`native/BUILD_RUNBOOK.md`](native/BUILD_RUNBOOK.md).

## How it's put together

The SwiftUI app lives in `native/Sources/OpenVoiceFlow/`. A separate Apple silicon helper in `native/SpeechHelper/` runs the optional MLX models.

| Piece | File | Job |
|---|---|---|
| App + menu bar | `OpenVoiceFlowApp.swift` | `MenuBarExtra`, login item, Dock policy |
| State machine | `AppController.swift` | idle → recording → transcribing → cleaning → pasting |
| Hotkey | `HotkeyEngine.swift` | CGEvent tap; one key watched, everything else passes through |
| Live dictation | `MuseDictation.swift`, `MuseStream.swift` | Explicit consent, per-take streaming and local fallback |
| Audio | `AudioCapture.swift` | 16 kHz mono capture, level metering |
| Local transcription | `Transcriber.swift`, `LocalSpeechEngine.swift`, `LocalModel.swift` | WhisperKit, model choices and the Apple silicon speech helper |
| Cleanup | `CleanupProvider.swift` | local and cloud text rewrite providers |
| Paste | `Paster.swift` | Direct text input, paste verification and optional clipboard delivery |
| HUD | `HUDController.swift` | the floating waveform pill |
| Dashboard | `DashboardView.swift` | history, stats, dictionary, snippets, styles, settings |
| Onboarding | `OnboardingView.swift` | permissions, engine choice, first dictation |

The repo also contains the **legacy Python app** (`voiceflow/`, ≤ 0.3.6) that the native app replaced. It is end-of-life, receives no security fixes, and its defaults differ from current policy — kept only for reference and for the macOS 12–13 fallback build. Don't start there.

## Contributing

Start with [CONTRIBUTING.md](CONTRIBUTING.md). The short version: pull requests are welcome, CI compiles the Swift app and runs the Python test suite on every PR (the website tests live in the separate site repo), and the maintainer reviews everything. Good first contributions: try the app and file honest bug reports, add an XCTest target (we want one), improve accuracy for your language.

## Privacy and security

The one-page version: audio on-device by default, optional audio to Meta live or through OpenRouter after release with your own key, separate opt-in cloud text cleanup, keys in the Keychain; aggregate usage sharing, technical crash reports and dictation-error reports have separate switches. Automatic reports exclude dictation text. Full statements: [PRIVACY.md](PRIVACY.md) · [SECURITY.md](SECURITY.md) · [threat model](THREAT_MODEL.md). To report a vulnerability, see [SECURITY.md](SECURITY.md).

## License

OpenVoiceFlow is free and open source software under the
**[GNU Affero General Public License v3.0](LICENSE)** (AGPL-3.0).

Use it for anything, including at work, with no permission to ask for and
nothing to pay. If you convey a modified version, or let people use one over a
network, the AGPL asks you to publish that version's complete corresponding
source under the same license. Keep the notices, state **"Based on
OpenVoiceFlow by Shimoverse Studios"** with a link to the
[original source](https://github.com/shimoverse/openvoiceflow), and rename your
fork — the license grants no rights in the OpenVoiceFlow name or logo. Those
two conditions are additional terms under AGPL Section 7, recorded in
[NOTICE](NOTICE).

There is no second license and nothing to buy. If you build something on
OpenVoiceFlow we would like to hear about it at **contact@openvoiceflow.com** —
a request, not a condition of the license.

Copyright © 2025–2026 **Shimoverse Studios**. See [LICENSING.md](LICENSING.md),
[TRADEMARKS.md](TRADEMARKS.md),
[legal/LEGACY_MIT_PORTIONS.md](legal/LEGACY_MIT_PORTIONS.md), and
[legal/THIRD_PARTY_NOTICES.md](legal/THIRD_PARTY_NOTICES.md).
