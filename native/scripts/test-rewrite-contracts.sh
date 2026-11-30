#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
scratch="$root/.build/rewrite-contracts"
mkdir -p "$scratch"
swiftc "$root"/native/Sources/OpenVoiceFlow/{Settings,HotkeyEngine,CleanupProvider,RewriteRouting,NativeRewrite,DictationDestination,DictationCapture}.swift "$root/native/Tests/RewriteContracts.swift" -o "$scratch/rewrite"
"$scratch/rewrite"
swiftc "$root/native/Sources/OpenVoiceFlow/DictationLifecycle.swift" "$root/native/Tests/DictationLifecycleContracts.swift" -o "$scratch/lifecycle"
"$scratch/lifecycle"
swiftc "$root"/native/Sources/OpenVoiceFlow/{Settings,HotkeyEngine,CleanupProvider,RewriteRouting,NativeRewrite,DictationDestination,DictationCapture}.swift "$root/native/Tests/HotkeySnapshotContracts.swift" -o "$scratch/hotkey"
"$scratch/hotkey"
swiftc "$root"/native/Sources/OpenVoiceFlow/{Settings,HotkeyEngine,CleanupProvider,RewriteRouting,NativeRewrite,DictationDestination,DictationCapture}.swift "$root/native/Tests/ProviderTransportContracts.swift" -o "$scratch/transport"
"$scratch/transport"
