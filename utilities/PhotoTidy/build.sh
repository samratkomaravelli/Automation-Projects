#!/bin/bash
# Builds PhotoTidy.app into ./build and (with --open) launches it.
set -euo pipefail
cd "$(dirname "$0")"

APP=build/PhotoTidy.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -parse-as-library -swift-version 5 \
  -target "$(uname -m)-apple-macos14.0" \
  -o "$APP/Contents/MacOS/PhotoTidy" Sources/*.swift

cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>PhotoTidy</string>
  <key>CFBundleDisplayName</key><string>PhotoTidy</string>
  <key>CFBundleIdentifier</key><string>local.phototidy.app</string>
  <key>CFBundleExecutable</key><string>PhotoTidy</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSPhotoLibraryUsageDescription</key>
  <string>PhotoTidy looks through your photos and videos to find duplicates, blurry shots and large files you might want to remove.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "Built $APP"
[[ "${1:-}" == "--open" ]] && open "$APP"
exit 0
