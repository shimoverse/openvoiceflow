# Local transcription is not the same as optional cloud text cleanup

**Answer:** OpenVoiceFlow turns microphone audio into a transcript with a local speech engine by default. It can then optionally rewrite that *text*: Off (raw), the on-device Apple system model where available, local Ollama, or a cloud provider you explicitly select. “Audio stays on-device” does not imply “every byte or every dictated word stays on-device.” This OpenVoiceFlow project explainer follows native [v0.8.8](https://github.com/shimoverse/openvoiceflow/releases/tag/native-v0.8.8), source-checked December 19, 2026 (Pacific time). It is not an independent security audit.

## Two operations, two trust boundaries

Under **Settings → Speech → Live dictation**, choose where microphone audio goes.

| Speech provider | What happens |
|---|---|
| **On this Mac** (default) | [Parakeet, Whisper or another local engine](choose-speech-model.md) transcribes locally once prepared. Downloads need a connection. |
| **Meta Muse · Live** | Audio streams directly to Meta while you speak. |
| **OpenRouter · After release** | The full recording goes to OpenRouter after you release the key. |

Cloud speech requires a separate opt-in and your own key. Charges may apply. Meetings and Retry stay local. Recording or importing meetings saves audio and transcripts on the Mac. See the [released speech controls](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/Sources/OpenVoiceFlow/SpeechSettings.swift) and [privacy inventory](../PRIVACY.md).

Next, the controller receives the raw transcript. An exact snippet trigger can expand locally without a rewrite call. Otherwise, the app selects a rewrite mode from the destination app or your manual choice: **AI Prompt** prepares a request rather than answering it; **Human** shapes a message. With cleanup **Off**, the raw transcript makes no rewrite request. On supported Macs, the optional Apple system model rewrites locally; **Ollama** uses a localhost service. A selected cloud backend makes a network request carrying the transcript and relevant Know-Me profile, dictionary, and snippet context as text; the [provider implementation](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/Sources/OpenVoiceFlow/CleanupProvider.swift) separates editing instructions from dictated data. Names, vocabulary and snippet hints can be as sensitive as the sentence itself.

The [controller](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/Sources/OpenVoiceFlow/AppController.swift) uses a faithful-looking rewrite or visibly falls back to the full raw transcript if the provider fails or output looks unsafe. These checks cannot prove every rewrite preserves meaning. With **Paste automatically** on, **Current field** follows focus within the original app. With clipboard copying on, this can include a password field. **Original field only** checks for the same editable field. Finished non-private dictations go to local History even if paste fails. **Private dictation** keeps speech local and skips cleanup, History, previews, Retry and shortcut recovery. The destination can retain the text. Clipboard managers may retain it when Copy is on. A synthetic paste event is not proof that the target consumed it. A later switch from cloud cleanup to Off cannot retract earlier submissions; the chosen provider's terms govern its requests.

## Why “offline” needs a qualifier

With **On this Mac** selected, a Mac can transcribe with Wi-Fi off after the selected model is ready, and with cleanup Off there is no cleanup request. That does **not** mean the app is universally network-silent. Model downloads and Sparkle signed update checks are separate. Anonymous aggregate usage sharing and automatic technical crash reports are on by default, with separate switches under **Settings → Privacy + Updates**. The usage payload does not include dictated text or personal context, according to the [project privacy policy](../PRIVACY.md). An Ollama service must be installed and configured; cloud text cleanup needs its chosen provider reachable. Follow a controlled [Wi-Fi-off trial](verify-offline.md) rather than treating a product label as a test result.

## Common questions

### Can a cloud cleanup provider hear my voice?

The cleanup request carries text, not microphone audio; the text and context can still be sensitive.

### Does disabling usage sharing turn off cloud cleanup?

No. They are distinct controls. See [cleanup settings](choose-cleanup.md) and [privacy details](../PRIVACY.md).

This project is [AGPL-3.0](../LICENSE); [NOTICE](../NOTICE) adds attribution and trademark terms for derivatives, not a guarantee about third-party processors.

[All user guides](README.md) · [Troubleshoot dictation](troubleshoot-dictation.md)
