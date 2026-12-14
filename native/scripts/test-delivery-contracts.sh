#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$root/.build/rewrite-contracts"
swiftc "$root"/native/Sources/OpenVoiceFlow/{Paster,DictationDestination}.swift "$root/native/Tests/DeliveryContracts.swift" -o "$root/.build/rewrite-contracts/delivery"
"$root/.build/rewrite-contracts/delivery"
swiftc "$root"/native/Sources/OpenVoiceFlow/{Paster,DictationDestination,DictationLifecycle}.swift "$root/native/Tests/DestinationContracts.swift" -o "$root/.build/rewrite-contracts/destination"
"$root/.build/rewrite-contracts/destination"
swiftc "$root"/native/Sources/OpenVoiceFlow/{DictationDestination,ElectronAccessibilityPrewarmer}.swift "$root/native/Tests/ElectronAccessibilityContracts.swift" -o "$root/.build/rewrite-contracts/electron-accessibility"
"$root/.build/rewrite-contracts/electron-accessibility"
python3 "$root/native/Tests/vscode_preparation_contract.py"
python3 "$root/native/Tests/paste_last_contract.py"
swiftc "$root"/native/Sources/OpenVoiceFlow/{Paster,DictationDestination}.swift "$root/native/Tests/ExplicitCopyContracts.swift" -o "$root/.build/rewrite-contracts/explicit-copy"
"$root/.build/rewrite-contracts/explicit-copy"
