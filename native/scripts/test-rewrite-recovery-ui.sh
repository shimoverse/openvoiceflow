#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
scratch="$root/.build/provider-recovery/ui"
mkdir -p "$scratch"
swiftc "$root"/native/Sources/OpenVoiceFlow/{Settings,HotkeyEngine,CleanupProvider,RewriteRouting,NativeRewrite,DictationDestination,DictationCapture,CloudRewriteGate,RewriteRecoveryView}.swift \
  "$root/native/Tests/RewriteRecoveryUIFixture.swift" -o "$scratch/recovery-ui"
"$scratch/recovery-ui"
python3 "$root/native/Tests/rewrite_settings_ui.py"
