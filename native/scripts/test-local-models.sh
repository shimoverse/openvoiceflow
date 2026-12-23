#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc -parse-as-library Sources/OpenVoiceFlow/{LocalModel,LocalModelFiles,SpeechFrames,LocalSpeechEngine,WhistleEngine}.swift \
  Tests/LocalModels.swift -o "$tmp/test"
"$tmp/test" Resources/LocalModels.json
python3 Tests/early_parakeet.py
