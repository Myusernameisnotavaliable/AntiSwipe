#!/bin/bash
# Builds Build/AntiSwipe.app for Apple silicon and Intel Macs, then refreshes
# the download zip the site serves. Run it in Terminal: ./build.sh
# Only the Command Line Tools are needed; full Xcode is not.
set -euo pipefail

cd "$(dirname "$0")"

APP="Build/AntiSwipe.app"
SDK="$(xcrun --show-sdk-path)"
WORK=".build/arch"

echo "Building AntiSwipe for arm64 and x86_64."
rm -rf "$APP" "$WORK"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$WORK"
cp Resources/Info.plist "$APP/Contents/Info.plist"

swiftc -sdk "$SDK" -target arm64-apple-macos13.0 -module-name AntiSwipe -O \
    -o "$WORK/AntiSwipe-arm64" Sources/AntiSwipe/*.swift
swiftc -sdk "$SDK" -target x86_64-apple-macos13.0 -module-name AntiSwipe -O \
    -o "$WORK/AntiSwipe-x86_64" Sources/AntiSwipe/*.swift
lipo -create "$WORK/AntiSwipe-arm64" "$WORK/AntiSwipe-x86_64" \
    -output "$APP/Contents/MacOS/AntiSwipe"

# An ad-hoc signature keeps the Input Monitoring permission tied to this build.
if codesign --force --sign - "$APP" >/dev/null 2>&1; then
    echo "Signed ad-hoc."
else
    echo "Note: could not sign the app, but it still runs."
fi

# The zip the download page serves.
rm -f Build/AntiSwipe.zip
ditto -c -k --keepParent "$APP" Build/AntiSwipe.zip
mkdir -p site/downloads
cp Build/AntiSwipe.zip site/downloads/AntiSwipe.zip

echo "Built $APP"
echo "Built Build/AntiSwipe.zip and site/downloads/AntiSwipe.zip"
echo "Open the app with: open \"$APP\""
