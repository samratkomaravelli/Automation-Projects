#!/bin/bash
# Builds an UNSIGNED PhotoTidy .ipa into ./dist with a unique timestamped name.
# Sign it before installing (Sideloadly, AltStore, or Xcode with your Apple ID).
set -euo pipefail
cd "$(dirname "$0")"

xcodebuild -project PhotoTidy.xcodeproj -scheme PhotoTidy -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build | tail -1

APP=build/DerivedData/Build/Products/Release-iphoneos/PhotoTidy.app
STAMP=$(date +%Y%m%d-%H%M%S)
OUT="dist/PhotoTidy-iOS-$STAMP-unsigned.ipa"
rm -rf build/ipa && mkdir -p build/ipa/Payload dist
cp -R "$APP" build/ipa/Payload/
(cd build/ipa && zip -qr "../../$OUT" Payload)
echo "Wrote $OUT"
