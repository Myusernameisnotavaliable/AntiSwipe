#!/bin/bash
# Builds a universal (Apple Silicon + Intel) AntiSwipe.app and AntiSwipe.zip.
# Requires Xcode or the Xcode Command Line Tools:  xcode-select --install
set -euo pipefail
cd "$(dirname "$0")"

APP="build/AntiSwipe.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for ARCH in arm64 x86_64; do
  swiftc -O -parse-as-library -target "$ARCH-apple-macos13.0" \
    AntiSwipe.swift -o "build/AntiSwipe-$ARCH"
done
lipo -create build/AntiSwipe-arm64 build/AntiSwipe-x86_64 -output "$APP/Contents/MacOS/AntiSwipe"
rm build/AntiSwipe-arm64 build/AntiSwipe-x86_64

swift make_icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf build/AppIcon.iconset

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>AntiSwipe</string>
  <key>CFBundleDisplayName</key><string>AntiSwipe</string>
  <key>CFBundleExecutable</key><string>AntiSwipe</string>
  <key>CFBundleIdentifier</key><string>com.antiswipe.app</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP"
ditto -c -k --keepParent "$APP" build/AntiSwipe.zip

echo "Done: $APP and build/AntiSwipe.zip"
