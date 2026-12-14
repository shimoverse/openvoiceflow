#!/bin/bash
set -euo pipefail
source_app="$SRCROOT/SpeechHelper/.build/Build/Products/Release/LocalSpeech.app"
if [[ ! -x "$source_app/Contents/MacOS/LocalSpeech" ]]; then
  if [[ "${ACTION:-}" == "install" ]]; then
    echo "error: Build the local speech helper before archiving"
    exit 1
  fi
  echo "warning: Run bash SpeechHelper/build.sh to enable Apple silicon speech models"
  exit 0
fi
dest="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers/LocalSpeech.app"
mkdir -p "$(dirname "$dest")"
ditto "$source_app" "$dest"
if [[ "${CODE_SIGNING_ALLOWED:-YES}" == "YES" ]]; then
  identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
  args=(--options runtime)
  if [[ "$identity" != "-" ]]; then args+=(--timestamp); fi
  # Xcode copies its Swift compatibility runtime even in unsigned builds.
  # Sign nested code first, then seal and validate the complete helper.
  for library in "$dest"/Contents/Frameworks/*.dylib; do
    [[ -f "$library" ]] || continue
    codesign --force "${args[@]}" --sign "$identity" "$library"
  done
  codesign --force "${args[@]}" --sign "$identity" "$dest"
  codesign --verify --deep --strict "$dest"
fi
