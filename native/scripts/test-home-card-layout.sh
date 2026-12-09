#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$(mktemp "${TMPDIR:-/tmp/}home-card-layout.XXXXXX")"
trap 'rm -f "$BIN"' EXIT
swiftc -o "$BIN" \
  "$ROOT/Sources/OpenVoiceFlow/HomeCardRow.swift" \
  "$ROOT/Tests/HomeCardLayoutTest.swift"
"$BIN"
