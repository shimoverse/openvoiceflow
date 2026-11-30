#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$root/.build/rewrite-contracts"
swiftc "$root"/native/Sources/OpenVoiceFlow/{Paster,DictationDestination}.swift "$root/native/Tests/DeliveryContracts.swift" -o "$root/.build/rewrite-contracts/delivery"
"$root/.build/rewrite-contracts/delivery"
swiftc "$root"/native/Sources/OpenVoiceFlow/{Paster,DictationDestination,DictationLifecycle}.swift "$root/native/Tests/DestinationContracts.swift" -o "$root/.build/rewrite-contracts/destination"
"$root/.build/rewrite-contracts/destination"
swiftc "$root"/native/Sources/OpenVoiceFlow/{Paster,DictationDestination}.swift "$root/native/Tests/ExplicitCopyContracts.swift" -o "$root/.build/rewrite-contracts/explicit-copy"
"$root/.build/rewrite-contracts/explicit-copy"
