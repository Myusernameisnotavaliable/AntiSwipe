#!/bin/bash
# Builds a universal (Apple Silicon + Intel) AntiSwipe.app and AntiSwipe.zip.
# Requires Xcode or the Xcode Command Line Tools:  xcode-select --install
set -euo pipefail
cd "$(dirname "$0")"

VERSION="1.0.0"   # bump this to publish an update; site/version.json is written from it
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
if ! iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null; then
  # iconutil refuses some sets; one 512 icon is enough on macOS 11 and later.
  sips -s format icns build/AppIcon.iconset/icon_512x512.png \
    --out "$APP/Contents/Resources/AppIcon.icns" >/dev/null
fi
rm -rf build/AppIcon.iconset

cat > "$APP/Contents/Info.plist" <<PLIST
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
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP"
ditto -c -k --keepParent "$APP" build/AntiSwipe.zip

# The page and the app's updates read these two, so both always serve this build.
mkdir -p site/downloads
cp build/AntiSwipe.zip site/downloads/AntiSwipe.zip
cat > site/version.json <<JSON
{
  "version": "$VERSION",
  "zip": "https://raw.githubusercontent.com/Myusernameisnotavaliable/AntiSwipe/main/site/downloads/AntiSwipe.zip",
  "notes": "Locks the swipes on your screen, with the shortcut you choose."
}
JSON

echo "Done: $APP, build/AntiSwipe.zip and site/version.json"
