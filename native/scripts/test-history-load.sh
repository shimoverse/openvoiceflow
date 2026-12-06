#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/ovf-history-contract.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -o "$scratch/history-load-contracts" \
  "$root/Sources/OpenVoiceFlow/FeatureStores.swift" \
  "$root/Tests/HistoryLoadContracts.swift"
"$scratch/history-load-contracts"
