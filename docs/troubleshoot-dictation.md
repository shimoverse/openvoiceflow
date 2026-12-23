# Troubleshoot a silent hotkey or missing pasted text on Mac

**Short answer:** Check the three macOS grants—Microphone, Input Monitoring, and Accessibility—then test the selected model and the focused text field separately. Input Monitoring lets OpenVoiceFlow detect the chosen push-to-talk key; Microphone lets it capture speech; Accessibility lets it synthesize ⌘V. A failure at one stage does not prove the others are broken. These instructions cover native [v0.8.8](https://github.com/shimoverse/openvoiceflow/releases/tag/native-v0.8.8), source-checked December 19, 2026 (Pacific time), not the legacy Python build.

## Before testing

Use macOS 14 or later and the native app. Complete onboarding with a downloaded local speech model while connected to the internet. Open a disposable text field, such as a new note, and make sure it has the insertion cursor; avoid passwords or sensitive content during diagnosis. In the app's Settings, note your chosen hotkey (default `fn`), selected speech engine, and whether **Paste automatically** is on. The [settings defaults in the released source](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/Sources/OpenVoiceFlow/Settings.swift) and [model preparation flow](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/Sources/OpenVoiceFlow/AppController.swift) show why a model must be ready before the first useful take.

## Find the failing stage

1. In **System Settings → Privacy & Security**, check **Microphone**, **Accessibility**, and **Input Monitoring** for OpenVoiceFlow. The app requests them during onboarding; macOS owns these grants, and revocation can affect an existing installation. Return to the app and retry after changing a grant. The [native permission implementation](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/Sources/OpenVoiceFlow/Permissions.swift) checks all three separately.
2. Hold the *configured* hotkey, speak a full short sentence, then release. If no recording indication appears, first confirm the menu-bar app is running and not paused, the hotkey is the one you are pressing, and Input Monitoring is granted. If you changed the hotkey, test the new key rather than assuming `fn`. The app's [hotkey startup path](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/Sources/OpenVoiceFlow/AppController.swift) can fail when the event tap cannot start.
3. If recording begins but the app reports **Microphone unavailable**, the app has already retried a rejected microphone connection once. Check the Microphone grant and the active mic in macOS. Try a normal-length take: a release that is too quick, a silent input, or an unprepared model can yield no useful transcript. If Settings shows a model-preparation error, reconnect, use **Try again**, and wait until that model is ready before an offline test.
4. If the transcript is missing from your editor, check for a delayed paste first. Open **History**, find the finished dictation and press **Copy**. Alternatively, set **Paste last dictation** under **Settings → Paste & Clipboard**, click the right field and press your chosen shortcut once. **Private dictation** skips both recovery methods and requires automatic paste.

## Check where text goes

Under **Settings → Paste & Clipboard**, check **Paste automatically** and **Paste into**. The [paste checks](https://github.com/shimoverse/openvoiceflow/blob/50354f54b8cc0765d0153c838ac8a0012798a27c/native/Sources/OpenVoiceFlow/Paster.swift) depend on your choice.

- **Current field** is the default with no saved preference. Stay in the same app and keep the cursor where you want the text. Moving focus can redirect the paste to another window or even a password field.
- **Original field only** requires the same verified editable field and skips protected or unrecognized editors. Updates translate the old Paste at cursor switch to Current field for On or Original field only for Off.

With **Copy finished dictation to clipboard** off, the app briefly uses the clipboard, then restores the previous contents unless you copied something newer. In ChatGPT and Codex on Mac, allow two seconds after paste before using ⌘V elsewhere. During that time you might paste the dictation again. Clipboard managers can keep a copy.

In the next release, if the editor inserts a previous copy or misses a paste, turn on **Settings → Paste & Clipboard → Give slow editors more time**. Allow two seconds before pressing ⌘V elsewhere. The text stays available to other apps during this time, including for private dictation. To report a miss, choose **History → Report a problem → My dictation didn’t paste**. Leave out the text of your dictation.

## If it still fails

Test the same sentence in a second ordinary text editor to separate a target-app restriction from a capture problem. Revisit the app's model status and permission status rather than toggling unrelated cloud settings: AI cleanup is **Off** by default and is not required for dictation. If you file an [issue](https://github.com/shimoverse/openvoiceflow/issues), include macOS and app version, selected hotkey/model, the visible error, which of the four stages failed, and whether manual ⌘V worked; do **not** attach private recordings or transcripts. See the [offline verification checklist](verify-offline.md) once the online baseline works, or the [cleanup choices](choose-cleanup.md) if text arrives but its phrasing is not what you expected.

[All user guides](README.md) · [Privacy and permissions](../PRIVACY.md)
