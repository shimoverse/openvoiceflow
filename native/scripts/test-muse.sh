#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/ovf-muse.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -parse-as-library native/Sources/OpenVoiceFlow/{MuseDictation,MuseStream,LocalSpeechProgress}.swift \
    native/Tests/MuseContracts.swift -o "$scratch/muse"
"$scratch/muse"
