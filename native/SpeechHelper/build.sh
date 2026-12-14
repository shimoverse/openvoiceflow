#!/bin/bash
# Keep MLX and its tokenizer dependencies out of the universal WhisperKit process.
set -euo pipefail
cd "$(dirname "$0")"
version=ea001a1087a813abd1d73d7267fb9f807bddb319
digest=96c4ca05131ef3a18602340c6da2fc43e878eb4a0318fb688d541f42c544363e
mkdir -p Vendor/mlx-audio-swift
archive="Vendor/$version.tar.gz"
if [[ ! -f "$archive" ]]; then
  curl --fail --location --retry 3 --proto '=https' "https://codeload.github.com/Blaizzy/mlx-audio-swift/tar.gz/$version" -o "$archive.tmp"
  mv "$archive.tmp" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 -c -
tar xzf "$archive" -C Vendor/mlx-audio-swift --strip-components 1
# Trelis requires <|mixedcode|> immediately after the Hindi language token.
patch -s -d Vendor/mlx-audio-swift -p1 < tara.patch
xcodegen generate
lock=LocalSpeech.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
mkdir -p "$lock"
cp Package.resolved "$lock/"
xcodebuild -quiet -project LocalSpeech.xcodeproj -scheme LocalSpeech -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/.build" \
  -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build

# Include the third-party license texts in the distributed helper.
licenses=.build/Build/Products/Release/LocalSpeech.app/Contents/Resources/ThirdParty.txt
for license in Vendor/mlx-audio-swift/LICENSE .build/SourcePackages/checkouts/*/LICENSE* \
  .build/SourcePackages/checkouts/mlx-swift/Source/Cmlx/mlx/LICENSE; do
  printf '\n%s\n\n' "$(basename "$(dirname "$license")")"
  cat "$license"
done > "$licenses"
