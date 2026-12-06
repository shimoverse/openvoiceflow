#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/ovf-remaining-stores.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
# Compile the actual store owners without unrelated network/UI client dependencies.
python3 - "$root" "$scratch" <<'PY'
from pathlib import Path
import sys
source, scratch = map(Path, sys.argv[1:])
for name, boundary in [("AnalyticsStore.swift", "// MARK: - Wire types"), ("ReferralStore.swift", "// MARK: - Client")]:
    text = (source / "Sources/OpenVoiceFlow" / name).read_text()
    (scratch / name).write_text(text.split(boundary, 1)[0])
PY
swiftc -o "$scratch/remaining-store-contracts" \
  "$root/Sources/OpenVoiceFlow/FeatureStores.swift" \
  "$root/Sources/OpenVoiceFlow/UsageCounters.swift" \
  "$root/Sources/OpenVoiceFlow/LeaderboardAlias.swift" \
  "$scratch/AnalyticsStore.swift" "$scratch/ReferralStore.swift" \
  "$root/Tests/RemainingStoreContracts.swift"
"$scratch/remaining-store-contracts"
