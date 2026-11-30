# Choose raw, on-device, Ollama, or cloud text rewriting

**Short answer:** In Dashboard → Settings → **AI CLEANUP**, choose a **Rewrite provider (explicit choice)**. **Off** keeps the raw local transcript. **On-device (Apple, experimental)** uses the Mac's available system model without uploading dictation text. **Ollama** uses a separately installed local service. OpenRouter, OpenAI, Anthropic, and Groq send transcript text and applicable personal context to the chosen provider under your own key. This describes native [v0.6.7](https://github.com/shimoverse/openvoiceflow/releases/tag/native-v0.6.7), source-checked November 30, 2026 (Pacific time).

## Choose a provider deliberately

All modes begin with on-device speech recognition. Existing installations keep **Off** until you select another provider. The [released Settings model](https://github.com/shimoverse/openvoiceflow/blob/7feb064ad0d1839d5a0f4dbe03aa9d871dbdc876/native/Sources/OpenVoiceFlow/Settings.swift) defaults to backend `none`; the [released Settings UI](https://github.com/shimoverse/openvoiceflow/blob/7feb064ad0d1839d5a0f4dbe03aa9d871dbdc876/native/Sources/OpenVoiceFlow/DashboardView.swift) uses an explicit provider picker rather than a toggle that silently chooses a cloud service.

| Provider | Dictation-text destination | What to expect |
|---|---|---|
| **Off** | No rewrite request | Raw transcript; local exact snippets can still expand. The mode control says **Raw transcript — rewriting off**. |
| **On-device (Apple, experimental)** | Apple system language model on this Mac | Available only on supported Macs with Apple Intelligence ready. No API key or cloud cleanup request. It can miss corrections or leave text unchanged; review important text. |
| **Ollama (local)** | `localhost:11434` | Install, run and configure Ollama and a compatible model separately. Do not assume every Ollama setup is offline. |
| **Cloud** | Selected OpenRouter, OpenAI, Anthropic, or Groq API | Supply your own key in macOS Keychain. Transcript text and relevant Know-Me, dictionary, and snippet hints leave the Mac under that provider's terms and charges; microphone audio does not. |

Select **AI Prompt** to turn speech into a clearer *request to paste*, not an answer. **Human** makes a natural message. With **Automatic**, Discord and supported native AI apps choose AI Prompt; Notes and Slack choose Human. Browsers default to Human; choose the browser's AI Prompt mode manually when using an AI composer. The app does not inspect browser pages to guess. These are [app-specific controls](https://github.com/shimoverse/openvoiceflow/blob/7feb064ad0d1839d5a0f4dbe03aa9d871dbdc876/native/Sources/OpenVoiceFlow/RewriteRouting.swift), not a guarantee that every AI tool is identified.

A rewrite that fails or appears unsafe falls back to the **complete raw transcript** with a visible status. Checks reduce answer-like output and changed names, numbers or URLs; they cannot prove semantic fidelity. If the original field changes, is secure, or cannot be verified, open **Review results / Copy…** in the menu instead of expecting an automatic paste. The [provider implementation](https://github.com/shimoverse/openvoiceflow/blob/7feb064ad0d1839d5a0f4dbe03aa9d871dbdc876/native/Sources/OpenVoiceFlow/CleanupProvider.swift) keeps cloud selection explicit; turning it Off does not retract requests already sent.

## Try a harmless sample

First dictate a nonsensitive sentence with **Off** and confirm raw transcription. If you want rewriting without a cloud text transfer, select On-device (Apple) if available or set up Ollama, then try the same sample. For cloud cleanup, review the provider's current terms and do not include personal context you would not send to that provider. The [privacy policy](../PRIVACY.md) separates dictation cleanup, signed update checks, and opt-out anonymous aggregate usage sharing; **Off** is not a blanket no-network setting.

## Common questions

### Is Ollama or a cloud provider the default?

No. Cleanup stays Off until you explicitly choose a provider.

### Does Off mean verbatim audio-to-text?

No: local voice commands and exact snippet triggers can still transform text without model-based rewriting.

For a disconnected experiment, follow the [Wi-Fi-off checklist](verify-offline.md); for data flow, read [local transcription versus cleanup](local-transcription-and-cleanup.md).

[All user guides](README.md) · [Privacy policy](../PRIVACY.md)
