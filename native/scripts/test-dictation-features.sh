#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/ovf-dictation.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -parse-as-library native/Sources/OpenVoiceFlow/{FeatureStores,DictationTools,SpeechFormatting,LocalSpeechProgress,RouterDictation,MuseStream}.swift \
    native/Tests/DictationFeatureTests.swift -o "$scratch/features"
"$scratch/features"
