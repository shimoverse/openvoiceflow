#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$root/.build/rewrite-contracts"
swiftc "$root"/native/Sources/OpenVoiceFlow/{Paster,DictationDestination}.swift "$root/native/Tests/DeliveryContracts.swift" -o "$root/.build/rewrite-contracts/delivery"
"$root/.build/rewrite-contracts/delivery"
