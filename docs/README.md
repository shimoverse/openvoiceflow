# OpenVoiceFlow user guides

**Start here:** For the native macOS app, choose the problem you need to solve below. These are OpenVoiceFlow project documents, not independent product reviews. Checked against the native [v0.8.8](https://github.com/shimoverse/openvoiceflow/releases/tag/native-v0.8.8) source on December 19, 2026 (Pacific time). The legacy Python app has different controls; these instructions do not apply to it.

| Your question | Start with |
|---|---|
| Which model should I try for speed, live previews or Hindi? | [Choose a local model and check its speed](choose-speech-model.md) |
| The key does not start recording, the microphone is unavailable, or text does not paste | [Troubleshoot microphone, hotkey, and paste](troubleshoot-dictation.md) |
| Should I leave rewriting Off, use the Mac's local model, run Ollama, or choose a cloud provider? | [Choose a rewrite provider and mode](choose-cleanup.md) |
| Can I dictate with Wi-Fi off, and how do I check it on my own Mac? | [Verify an offline dictation workflow](verify-offline.md) |
| What is the distinction between local speech recognition and optional text cleanup? | [How the dictation and cleanup pipeline works](local-transcription-and-cleanup.md) |

First install [native v0.8.8](https://github.com/shimoverse/openvoiceflow/releases/tag/native-v0.8.8) on macOS 14 or later and complete onboarding, including a speech-model download. For downloads and general setup, use the [official website documentation](https://openvoiceflow.com/docs/); these GitHub guides complement rather than replace it. See the [privacy policy](../PRIVACY.md) for data flows, [security policy](../SECURITY.md) for reporting vulnerabilities, and [release notes](../CHANGELOG.md) for version changes.

For offline use, select **On this Mac** for speech and leave AI Cleanup **Off**. Meta Muse streams speech live when enabled. OpenRouter speech sends a complete recording after release. Optional cloud cleanup uses text and personal context. Downloads, updates, anonymous usage sharing and technical crash reports have separate network settings. [See what leaves your Mac](local-transcription-and-cleanup.md).

The source and these documents are under [AGPL-3.0](../LICENSE); [NOTICE](../NOTICE) records attribution and trademark terms for derivatives. Corrections are welcome through [GitHub issues](https://github.com/shimoverse/openvoiceflow/issues).
