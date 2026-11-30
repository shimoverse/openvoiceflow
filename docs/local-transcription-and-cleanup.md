# Local transcription is not the same as optional cloud text cleanup

**Answer:** OpenVoiceFlow turns microphone audio into a transcript with a local speech engine. It can then optionally rewrite that *text*: Off (raw), the on-device Apple system model where available, local Ollama, or a cloud provider you explicitly select. “Audio stays on-device” does not imply “every byte or every dictated word stays on-device.” This OpenVoiceFlow project explainer follows native [v0.6.7](https://github.com/shimoverse/openvoiceflow/releases/tag/native-v0.6.7), source-checked November 30, 2026 (Pacific time). It is not an independent security audit.

## Two operations, two trust boundaries

First, you hold the configured hotkey and the app captures microphone samples. Its default WhisperKit engine loads a speech model and transcribes on the Mac; an explicitly selected Whistle (Beta) engine instead uses a separately downloaded local executable in a network-denied sandbox. The model or executable may need an initial network download. The [tagged transcriber](https://github.com/shimoverse/openvoiceflow/blob/7feb064ad0d1839d5a0f4dbe03aa9d871dbdc876/native/Sources/OpenVoiceFlow/Transcriber.swift), [controller](https://github.com/shimoverse/openvoiceflow/blob/7feb064ad0d1839d5a0f4dbe03aa9d871dbdc876/native/Sources/OpenVoiceFlow/AppController.swift), and [privacy inventory](../PRIVACY.md) distinguish model acquisition from audio processing. Dictation audio is not the payload of the optional cleanup API. Meetings are different: explicit recording or import saves audio and transcripts locally, rather than treating audio as ephemeral dictation.

Next, the controller receives the raw transcript. An exact snippet trigger can expand locally without a rewrite call. Otherwise, the app selects a rewrite mode from the destination app or your manual choice: **AI Prompt** prepares a request rather than answering it; **Human** shapes a message. With cleanup **Off**, the raw transcript makes no rewrite request. On supported Macs, the optional Apple system model rewrites locally; **Ollama** uses a localhost service. A selected cloud backend makes a network request carrying the transcript and relevant Know-Me profile, dictionary, and snippet context as text; the [provider implementation](https://github.com/shimoverse/openvoiceflow/blob/7feb064ad0d1839d5a0f4dbe03aa9d871dbdc876/native/Sources/OpenVoiceFlow/CleanupProvider.swift) separates editing instructions from dictated data. Names, vocabulary and snippet hints can be as sensitive as the sentence itself.

The [controller](https://github.com/shimoverse/openvoiceflow/blob/7feb064ad0d1839d5a0f4dbe03aa9d871dbdc876/native/Sources/OpenVoiceFlow/AppController.swift) uses a faithful-looking rewrite or visibly falls back to the full raw transcript if the provider fails or output looks unsafe. These checks cannot prove every rewrite preserves meaning. With **Paste automatically** on, text is dispatched only if the original editable target still matches; otherwise it remains in a private in-memory results view for explicit Copy. A synthetic paste event is not proof that the target consumed it. A later switch from cloud cleanup to Off cannot retract earlier submissions; the chosen provider's terms govern its requests.

## Why “offline” needs a qualifier

A Mac can transcribe with Wi-Fi off after the selected model is ready, and with cleanup Off there is no cleanup request. That does **not** mean the app is universally network-silent. WhisperKit and opt-in Whistle model acquisition, Sparkle signed update checks, and default-on, opt-out anonymous aggregate usage/leaderboard sharing are separate flows. The usage payload does not include dictated text or personal context, according to the [project privacy policy](../PRIVACY.md). An Ollama service must be installed and configured; cloud text cleanup needs its chosen provider reachable. Follow a controlled [Wi-Fi-off trial](verify-offline.md) rather than treating a product label as a test result.

## Common questions

### Can a cloud cleanup provider hear my voice?

The cleanup request carries text, not microphone audio; the text and context can still be sensitive.

### Does disabling usage sharing turn off cloud cleanup?

No. They are distinct controls. See [cleanup settings](choose-cleanup.md) and [privacy details](../PRIVACY.md).

This project is [AGPL-3.0](../LICENSE); [NOTICE](../NOTICE) adds attribution and trademark terms for derivatives, not a guarantee about third-party processors.

[All user guides](README.md) · [Troubleshoot dictation](troubleshoot-dictation.md)
