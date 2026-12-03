#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$root/.build/hud-interaction"
swiftc -parse-as-library \
  "$root/native/Sources/OpenVoiceFlow/HUDPresentationPolicy.swift" \
  "$root/native/Tests/HUDInteractionContracts.swift" \
  -o "$root/.build/hud-interaction/contracts"
"$root/.build/hud-interaction/contracts"
python3 "$root/native/Tests/test_hud_wiring.py"
