#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swiftc -parse-as-library Sources/OpenVoiceFlow/CrashReporter.swift Tests/CrashReports.swift -o "$scratch/reports"
"$scratch/reports"
swiftc -parse-as-library Sources/OpenVoiceFlow/DictationDiagnostics.swift Tests/DictationDiagnosticContracts.swift -o "$scratch/dictation-reports"
"$scratch/dictation-reports"
