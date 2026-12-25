# Choose raw, on-device, Ollama, or cloud text rewriting

**Short answer:** In Settings → **AI Cleanup**, choose a **Rewrite provider**. **Off** skips rewriting. **On-device (Apple, experimental)** uses the Mac's available system model without uploading dictation text. **Ollama** uses a separately installed local service. OpenRouter, OpenAI, Anthropic, and Groq send transcript text and applicable personal context to the chosen provider under your own key. This describes native [v0.8.8](https://github.com/shimoverse/openvoiceflow/releases/tag/native-v0.8.8), source-checked December 19, 2026 (Pacific time).

## Choose a provider deliberately

Speech is a separate choice. **On this Mac** is the default. Meta Muse streams audio as you speak and OpenRouter speech uploads the recording after release if you enable either option. Private dictation uses local speech and skips rewriting. The [released Settings model](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/Sources/OpenVoiceFlow/Settings.swift) defaults to backend `none`; the [released Settings UI](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/Sources/OpenVoiceFlow/DashboardView.swift) uses an explicit provider picker rather than a toggle that silently chooses a cloud service.

| Provider | Dictation-text destination | What to expect |
|---|---|---|
| **Off** | No rewrite request | Raw transcript; local exact snippets can still expand. The mode control says **Raw transcript — rewriting off**. |
| **On-device (Apple, experimental)** | Apple system language model on this Mac | Available on supported Macs running macOS 26+ with Apple Intelligence ready. No API key or cloud cleanup request. It can miss corrections or leave text unchanged; review important text. |
| **Ollama (local)** | `localhost:11434` | Install, run and configure Ollama and a compatible model separately. Do not assume every Ollama setup is offline. |
| **Cloud** | Selected OpenRouter, OpenAI, Anthropic, or Groq API | Supply your own key in macOS Keychain. Transcript text and relevant Know-Me, dictionary, and snippet hints leave the Mac under that provider's terms and charges; microphone audio does not. |

Select **AI Prompt** to turn speech into a clearer *request to paste*, not an answer. **Human** makes a natural message. With **Automatic**, Discord and supported native AI apps choose AI Prompt; Notes and Slack choose Human. Browsers default to Human; choose the browser's AI Prompt mode manually when using an AI composer. The app does not inspect browser pages to guess. These are [app-specific controls](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/Sources/OpenVoiceFlow/RewriteRouting.swift), not a guarantee that every AI tool is identified.

A rewrite that fails or appears unsafe falls back to the **complete raw transcript** with a visible status. Checks reduce answer-like output and changed names, numbers or URLs; they cannot prove semantic fidelity. By default **Current field** follows focus within the same app. With clipboard copying on, this can include password fields. Choose **Original field only** to require the same verified editable field. Recover a missed non-private paste from **History**. The [provider implementation](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/Sources/OpenVoiceFlow/CleanupProvider.swift) keeps cloud selection explicit; turning it Off does not retract requests already sent.

## Try a harmless sample

First dictate a nonsensitive sentence with **Off** and confirm raw transcription. If you want rewriting without a cloud text transfer, select On-device (Apple) if available or set up Ollama, then try the same sample. For cloud cleanup, review the provider's current terms and do not include personal context you would not send to that provider. The [privacy policy](../PRIVACY.md) separates dictation cleanup, signed update checks, and opt-out anonymous aggregate usage sharing; **Off** is not a blanket no-network setting.

## Common questions

### Is Ollama or a cloud provider the default?

No. Cleanup stays Off until you explicitly choose a provider.

### Does Off mean verbatim audio-to-text?

No. Smart formatting, approved corrections and exact snippet triggers can still change the result locally.

For a disconnected experiment, follow the [Wi-Fi-off checklist](verify-offline.md); for data flow, read [local transcription versus cleanup](local-transcription-and-cleanup.md).

[All user guides](README.md) · [Privacy policy](../PRIVACY.md)
