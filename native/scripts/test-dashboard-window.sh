#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/ovf-window.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
fixture="$scratch/DashboardFixture.app/Contents"
mkdir -p "$fixture/MacOS"
cat > "$fixture/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.openvoiceflow.tests.window</string>
<key>CFBundleExecutable</key><string>DashboardFixture</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
swiftc -parse-as-library native/Sources/OpenVoiceFlow/DashboardPresenter.swift native/Tests/DashboardFixture.swift -o "$fixture/MacOS/DashboardFixture"
if [[ "${1:-}" == "--policy-only" ]]; then
    "$fixture/MacOS/DashboardFixture" --policy-only
else
    "$fixture/MacOS/DashboardFixture"
    "$fixture/MacOS/DashboardFixture" --accessory
fi
