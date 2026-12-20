# Choose a local speech model for Mac dictation

For fast English dictation on Apple silicon, start with **NVIDIA Parakeet V3**. It detects 25 languages and shows a live draft. For Hindi or Hinglish, try multilingual Whisper or Tara. On Intel, start with Whisper Small.

## Set up or switch

In version 0.8.9, **Settings → Speech** lists every supported language below your current speech engine. Parakeet detects the language automatically. For other models, choose a language from the menu. Use **Compare models** to check a different model before downloading it.

1. Open **Settings → Speech → Live dictation** and select **On this Mac**. You don’t need an API key for local speech.
2. In **Settings → Speech → Compare models**, select a model, expand its languages and choose **Use model**. Wait for the download to finish before going offline.
3. To see a draft, enable **Settings → Dictation → Show words as you speak**. Hold your shortcut in a new note and release it after a sentence. Only the final result goes to paste. Private dictation skips previews and History.

New installs suggest Parakeet on Apple silicon with a supported language, the speech helper available, mixed English and Hindi off and at least 6 GB free for setup. Otherwise, setup suggests Whisper Turbo or Small. Updates preserve your selection. If Home offers **Try Parakeet**, you can accept in one click. Whisper stays available while Parakeet prepares. You can switch back in Speech.

| Local model | Download shown | Live preview | When to try it |
|---|---:|:---:|---|
| NVIDIA Parakeet V3 | 2.5 GB | Yes | Fast English and 24 other European languages, detected automatically. No Hindi or Hinglish. |
| Whisper Small | 466 MB | Yes | A lighter starting point on Intel or with limited storage. |
| Whisper Large v3 Turbo | 1.6 GB | Yes | 99 languages including Hindi. Try full Large v3 (3.1 GB) for difficult recordings. |
| Qwen3-ASR 1.7B | 1.6 GB | No | 30 languages including Hindi, Cantonese and Arabic. |
| Trelis Tara | 1.7 GB | No | English, Hindi and mixed Hinglish. |

Parakeet, Qwen and Tara require Apple silicon. For mixed sentences enable **English + Hindi on this Mac** with multilingual Whisper, Qwen or Tara. [All local options](https://openvoiceflow.com/docs/models.html) include Whisper Tiny, Medium and experimental Whistle.

## Check your own wait

Use the same microphone, phrase and app for each model. Leave AI Cleanup Off for the first pass. On **Home → Dictation performance**, compare **Last wait** after each take. Expand the details to separate speech recognition and cleanup. The clock starts at key release and stops when text is ready, before paste. The session median combines up to 100 results across models and excludes private dictation. Check names and numbers too. A model that needs fewer corrections can save more time.

## How we measured Parakeet

On one Apple M3 Pro running macOS 26.6.2 and OpenVoiceFlow [v0.8.8](https://github.com/shimoverse/openvoiceflow/releases/tag/native-v0.8.8), the [bundled speech helper](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/SpeechHelper/Sources/Worker.swift) transcribed a **7.02-second synthetic English clip in 89 ms** (median over 11 requests). Starting the helper and loading the model took 7.12 seconds separately. The first request took 844 ms and is included in the median.

We generated the following sample with macOS `say` using Samantha at 165 words per minute, then converted it to mono 16 kHz float32 PCM.

> Please move the design review to Friday morning and send the new invitation to the team. I will bring the drawings and a list of questions.

We loaded the [pinned Parakeet V3 model](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/Resources/LocalModels.json) once, waited for the ready signal and timed each request from sending the language and full audio to receiving the complete text. We repeated the same clip in one process. Times in milliseconds were 844.4, 84.4, 84.3, 86.3, 90.9, 92.2, 88.8, 85.4, 94.2, 89.2 and 87.1.

This isolates recognition and communication with the helper. It excludes model loading, microphone capture, live previews, cleanup and paste. Different recordings, hardware and system load can change your results. This test doesn’t compare models or measure accuracy.

Checked against the [released model list](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/Sources/OpenVoiceFlow/LocalModel.swift) on December 19, 2026 (Pacific time).

[All user guides](README.md) · [Verify offline use](verify-offline.md) · [Privacy](../PRIVACY.md)
