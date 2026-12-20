# OpenVoiceFlow — native macOS app

**Status: shipping.** This is the app users run (v0.8.x, signed + notarized,
auto-updating via Sparkle). It replaced the legacy Python app at 0.4.0.

- Swift 5.10 / SwiftUI, no storyboards
- Min OS: **macOS 14.0** (WhisperKit's floor in practice; `project.yml` is
  the source of truth)
- Dependencies: WhisperKit 0.18.0, Sparkle 2.9.4 — pinned exactly in
  `project.yml`

## Build

Use Xcode 26.5 with the Metal Toolchain (`xcodebuild -downloadComponent MetalToolchain`).
The build scripts compile an arm64 speech helper separately to keep MLX and its tokenizer
dependencies independent of the universal WhisperKit application. For a manual Xcode build,
run `bash native/SpeechHelper/build.sh` first to include those choices. The helper uses
[MLX Audio Swift](https://github.com/Blaizzy/mlx-audio-swift) at the revision pinned in
that script. Its only source adjustment inserts Tara’s mixed-language prompt token.
The three model conversions are pinned with per-file digests in `Resources/LocalModels.json`.
No weights ship in the app. Run `bash native/scripts/test-local-models.sh` for offline checks.

```bash
brew install xcodegen
bash native/scripts/run-local.sh   # generate + build + launch (ad-hoc signed)
```

The `.xcodeproj` is generated from `project.yml`; edit the yml. For the
signed, notarized, stapled release pipeline — and why each step exists — read
[`BUILD_RUNBOOK.md`](BUILD_RUNBOOK.md).

## Module map (`Sources/OpenVoiceFlow/`)

| File | Job |
|---|---|
| `OpenVoiceFlowApp.swift` | entry point, menu bar, login item, Dock policy |
| `AppController.swift` | the state machine: idle → recording → transcribing → cleaning → pasting |
| `HotkeyEngine.swift` | CGEvent tap for the push-to-talk key |
| `AudioCapture.swift` | 16 kHz mono capture + level metering |
| `Transcriber.swift`, `LocalSpeechProgress.swift` | WhisperKit lifecycle, model downloads, stable local sentences and live previews |
| `MuseDictation.swift`, `MuseStream.swift`, `MuseSettingsView.swift` | Per-Mac opt-in, separate Keychain entry and one real-time speech connection per press |
| `MeetingRecorder.swift`, `MeetingStore.swift`, `MeetingSummarizer.swift` | private CAF meeting capture/pause, disk library, bounded local note generation |
| `LocalModel.swift`, `LocalSpeechEngine.swift` | Local model recommendations and the Apple silicon helper for Parakeet, Qwen and Tara |
| `DictationTools.swift`, `DictationViews.swift` | Session timing, smart formatting and approved corrections |
| `CleanupProvider.swift` | Optional local and cloud text rewriting |
| `Paster.swift` | ⌘V synthesis with clipboard restore |
| `HUDController.swift` | floating waveform HUD |
| `DashboardView.swift` | dashboard window (history, stats, dictionary, snippets, styles, settings) |
| `OnboardingView.swift` | first-run flow: permissions, engine choice, first dictation |
| `KnowMeInterview.swift` | the Know-Me profile interview |
| `FeatureStores.swift` | persisted stores: dictionary, snippets, styles, profile, history |
| `Settings.swift` | preferences (JSON in App Support) + Keychain wrapper |
| `Permissions.swift` | the three TCC permissions: status, request, deep links |
| `HelloCallout.swift` | onboarding's anchored "I live up there" callout |
| `StatusIcon.swift` | menu-bar icon renderer + animator |
| `DesignTokens.swift` | shared colors/metrics from the design system |
| `Updater.swift` | Sparkle wiring |

Design provenance for the UI lives in git history (phase-06 redesign);
`BUILD_RUNBOOK.md` covers release mechanics.

Meetings keep generated notes separate from editable personal notes. Stop drains
the entire transcript before bounded-window note generation and a topic title;
manual titles are preserved. On macOS 26 with Apple Intelligence available, a local model can group
sentences from the transcript. Other Macs use deterministic grouping.
Both paths retain source wording. See the [meeting notes contract](docs/meeting-notes-product-contract.md).

Failures retain audio/transcript
and offer retry. Paused audio is not written or counted in the saved duration;
Stop also works while paused. Recording consent can be dismissed only on Start
and reopened or reset in Meetings; macOS microphone permission is unchanged.
