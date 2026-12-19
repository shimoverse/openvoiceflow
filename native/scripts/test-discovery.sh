#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc -parse-as-library Sources/OpenVoiceFlow/{LocalModel,DesignTokens,LocalModelIcon,DiscoveryState,DiscoveryViews}.swift \
  Tests/Discovery.swift -o "$tmp/test"
"$tmp/test"
