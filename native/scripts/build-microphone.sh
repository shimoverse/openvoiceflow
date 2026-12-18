#!/usr/bin/env bash
# Match the app's Objective-C exception boundary in standalone Swift tests.
set -euo pipefail
native_dir="$(cd "$(dirname "$0")/.." && pwd)"
clang -fobjc-arc -fobjc-exceptions -fmodules -c "$native_dir/Sources/MicrophoneSupport/MicrophoneSupport.m" -o "$1"
