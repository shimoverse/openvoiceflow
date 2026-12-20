# Security Policy

OpenVoiceFlow is a free and open source macOS voice-dictation app under the
[GNU Affero General Public License v3.0](LICENSE), for any use including
organizational use. This document explains which versions get security fixes,
how to report a vulnerability, what to expect from us, and what is in scope.

Distributed derivatives and modified network versions must publish complete
corresponding source under the same license. Security reporting and licensing
are separate. See [LICENSING.md](LICENSING.md) for source-sharing,
prior-version, third-party, and brand details.

This is a **single-maintainer project**. Response is best-effort, on a human schedule. We
do **not** offer an SLA, and the project is **not** SOC 2 / ISO 27001 / HIPAA certified.
If your organization requires those, request separate permission before use;
OpenVoiceFlow is probably not the right fit.

---

## Supported versions

Only the current minor line gets security fixes. Older lines are frozen at their last
release.

| Version | Supported          | Notes                                                       |
|---------|--------------------|-------------------------------------------------------------|
| 0.8.x   | ✅ Yes             | Current native line. Fixes ship as in-app updates.          |
| 0.4–0.7.x | ❌ No              | Superseded native line. Update in-app to 0.8.x.             |
| 0.3.x   | ❌ No              | EOL — the legacy Python CLI line.                           |
| ≤ 0.2.x | ❌ No              | Frozen.                                                     |

Only 0.8.x is supported. We do not backport.

---

## Reporting a vulnerability

**Please do not open a public GitHub issue for security problems.**

### Preferred: GitHub private security advisory

Use GitHub's private vulnerability reporting:

> https://github.com/shimoverse/openvoiceflow/security/advisories/new

This goes to the maintainer privately, lets us collaborate on a fix in a private fork,
and is the easiest path to a CVE if one is warranted.

### If you can't use GitHub advisories

GitHub private vulnerability reporting is currently the only private channel.
If you have no GitHub account (or policy forbids it), open a plain GitHub issue
that says only "security report — please open a private channel" with **no
technical details**, and the maintainer will follow up. A dedicated security
email (with PGP key) will be published here if one is established.

### What to include

The more of this we have, the faster we can act:

- Affected version (Dashboard → Settings).
- macOS version and chip (Apple Silicon vs. Intel).
- A clear description of the issue and the impact you believe it has.
- Steps to reproduce, or a proof-of-concept.
- Any logs, stack traces, or screenshots that help.
- Whether you'd like credit in the release notes, and under what name/handle.

---

## Disclosure expectations

| Stage                     | Target                                                    |
|---------------------------|-----------------------------------------------------------|
| Acknowledgement           | Within **5 business days** of receipt.                    |
| Triage + initial assessment | Within **10 business days**.                            |
| Fix + coordinated disclosure window | **90 days** from the report, unless we agree otherwise. |
| CVE                       | We'll request one via GitHub if the issue is accepted and warrants it. |
| Credit                    | In the release notes for the fix, if you'd like it.       |

If we can't meet these targets (single-maintainer realities), we'll tell you and propose
a new timeline rather than go silent.

We ask, in return:

- Don't publicly disclose before the fix ships, or before the 90 days are up — whichever
  comes first.
- Don't pivot a vulnerability into actual user harm (no exfiltrating other users' data,
  no running the issue against users who haven't consented).
- Good-faith research is welcome and won't be met with legal threats.

No bug bounty. We can't pay; the project earns $0.

---

## What's in scope

- The native macOS app — everything under `native/` (the shipped `OpenVoiceFlow.app`).
- The Sparkle update feed and release pipeline (`.github/workflows/release-native.yml`, `native/scripts/`).
- The website and its download/appcast serving (the private `shimoverse/openvoiceflow-web` repo).
- The GitHub Actions workflows under `.github/workflows/`.
- The legacy Python package (`voiceflow/`, `install.sh`, `build-dmg.sh`) is EOL: reports are
  welcome for awareness, but fixes ship only if the macOS 12–13 fallback is affected.

Typical in-scope issues: path traversal or command injection in any of the above; a
config or env var that lets a local attacker escalate privileges or read another
user's files; API keys / transcripts / profile data ending up world-readable, leaked
over the network, or shipped somewhere we don't document; a compromised release
pipeline; a malicious LLM response or clipboard payload escaping its intended
boundary (arbitrary code execution rather than just bad text).

## What's out of scope

These are real concerns, but **not** ours to fix — please report them upstream:

- **Third-party LLM providers** (OpenRouter, OpenAI, Anthropic, Groq, Ollama). Report to
  the provider. We just send HTTPS requests to their published APIs.
- **whisper.cpp / ggml / whisper-stream.** Report upstream at
  https://github.com/ggerganov/whisper.cpp.
- **Homebrew** and packages it installs. Report to Homebrew or the package's upstream.
- **macOS itself** — kernel issues, Accessibility-API bypasses at the OS level, code
  signing infrastructure, Keychain. Report to Apple.
- **Your own LLM prompts.** `llm_prompt` is config-controlled; a hostile prompt is a
  config-tampering risk against yourself, not a vendor bug. Self-jailbreak is between
  you and your LLM.

If you're not sure, send it anyway and we'll route it.

---

## Native app permissions and data

Microphone captures speech. Input Monitoring detects the hotkey. Accessibility sends paste and, when enabled, checks whether the original editable field still matches. **Current field** can paste into a password field in the same app. **Original field only** requires verification. Corrections come from edits you approve in History.

Speech runs locally by default. Meta Muse and OpenRouter speech can receive audio if explicitly enabled. Cloud cleanup is a separate choice that sends transcript text and relevant personal context. Finished ordinary dictations are saved in local History even when paste fails. Private dictation skips History and recovery. Clipboard managers and destination apps can retain text.

Aggregate usage sharing and limited technical crash reports start on, with separate controls in **Settings → Privacy + Updates**. See [native data flows, permissions and defaults](PRIVACY.md). The [legacy threat model](THREAT_MODEL.md) applies to the retired Python app.

## CVE history

No advisories yet.

When we have one, it'll be linked here, in the relevant `CHANGELOG.md` entry, and as a
GitHub Security Advisory on the repo.

---

## Notes for reviewers

- The project is licensed under the GNU Affero General Public License v3.0; the maintainer is Shimoverse Studios (see `LICENSE`, `NOTICE`, and `LICENSING.md`).
- See [current privacy defaults](PRIVACY.md) and [compliance notes](COMPLIANCE.md).
