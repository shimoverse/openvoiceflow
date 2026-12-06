#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/ovf-analytics-sync.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
# Replace transport and default referral lookup: tests cannot contact the API or read personal files.
python3 - "$root" "$scratch" <<'PY'
from pathlib import Path
import sys
root, scratch = map(Path, sys.argv[1:])
source = (root / "Sources/OpenVoiceFlow/AnalyticsStore.swift").read_text()
assert source.count("URLSession.shared") == 4
assert source.count("ReferralAttributionCapture.pending") == 1
(scratch / "AnalyticsStore.swift").write_text(source.replace("URLSession.shared", "NoNetworkSession.shared").replace("ReferralAttributionCapture.pending", "(nil as ReferralAttribution?)"))
referral = (root / "Sources/OpenVoiceFlow/ReferralStore.swift").read_text()
(scratch / "ReferralStore.swift").write_text(referral.split("// MARK: - Client", 1)[0])
PY
swiftc -o "$scratch/analytics-sync-contracts" \
  "$root/Sources/OpenVoiceFlow/FeatureStores.swift" \
  "$root/Sources/OpenVoiceFlow/UsageCounters.swift" \
  "$root/Sources/OpenVoiceFlow/LeaderboardAlias.swift" \
  "$scratch/AnalyticsStore.swift" "$scratch/ReferralStore.swift" \
  "$root/Tests/AnalyticsSyncContracts.swift"
"$scratch/analytics-sync-contracts"
