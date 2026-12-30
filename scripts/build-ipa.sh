#!/usr/bin/env bash
# Builds an unsigned Release IPA for sideloading into build/GummyDice.ipa.
# Sideloading tools re-sign it with the installer's own Apple ID.
set -euo pipefail
cd "$(dirname "$0")/.."

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

xcodebuild -project GummyDice.xcodeproj -scheme GummyDice -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$work/dd" -quiet \
  CODE_SIGNING_ALLOWED=NO DEVELOPMENT_TEAM= build

mkdir -p "$work/Payload" build
cp -R "$work/dd/Build/Products/Release-iphoneos/GummyDice.app" "$work/Payload/"
# Drop local symbols, which embed the builder's home directory paths.
xcrun strip -S -x "$work/Payload/GummyDice.app/GummyDice"

rm -f build/GummyDice.ipa
(cd "$work" && zip -qry ipa.zip Payload)
mv "$work/ipa.zip" build/GummyDice.ipa
echo "build/GummyDice.ipa"
