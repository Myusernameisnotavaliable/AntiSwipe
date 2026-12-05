#!/bin/bash
# Builds a universal (Apple Silicon + Intel) AntiSwipe.app and AntiSwipe.zip.
# Requires Xcode or the Xcode Command Line Tools:  xcode-select --install
set -euo pipefail
cd "$(dirname "$0")"

VERSION="1.10.0"   # bump this to publish an update; site/version.json is written from it

# The app is built and signed in a temporary folder, not in the project: when the
# project sits in an iCloud or Dropbox folder the sync agent re-attaches
# com.apple.FinderInfo to anything new within a second or two, and codesign
# refuses a bundle that carries it. Building outside and shipping only finished
# files keeps the signature (and the zip free of ._ junk) intact.
OUT="$(mktemp -d "${TMPDIR:-/tmp}/antiswipe-build.XXXXXX")"
trap 'rm -rf "$OUT"' EXIT
APP="$OUT/AntiSwipe.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for ARCH in arm64 x86_64; do
  swiftc -O -parse-as-library -target "$ARCH-apple-macos13.0" \
    AntiSwipe.swift -o "$OUT/AntiSwipe-$ARCH"
done
lipo -create "$OUT/AntiSwipe-arm64" "$OUT/AntiSwipe-x86_64" -output "$APP/Contents/MacOS/AntiSwipe"
rm "$OUT/AntiSwipe-arm64" "$OUT/AntiSwipe-x86_64"

swift make_icon.swift "$OUT/AppIcon.iconset"
if ! iconutil -c icns "$OUT/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null; then
  # iconutil refuses some sets; one 512 icon is enough on macOS 11 and later.
  sips -s format icns "$OUT/AppIcon.iconset/icon_512x512.png" \
    --out "$APP/Contents/Resources/AppIcon.icns" >/dev/null
fi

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

# Every file macOS itself created here carries a provenance xattr, and ditto
# turns each of those into ._ junk inside the zip; stripping it loses nothing.
xattr -cr "$APP"
# Sign with the AntiSwipe Signing certificate when the keychain has it: macOS keys
# permissions to that certificate, which stays the same across every build, so
# Accessibility granted once is kept. Without it, ad-hoc, which changes with every
# build and makes macOS ask again.
if security find-identity -v -p codesigning 2>/dev/null | grep -q '"AntiSwipe Signing"'; then
  IDENTITY="AntiSwipe Signing"
else
  IDENTITY="-"
fi
codesign --force --deep --sign "$IDENTITY" "$APP"
echo "Signed with $IDENTITY"
# Refuse to ship a bundle whose signature does not check out.
codesign --verify --strict --verbose=2 "$APP"
ditto -c -k --keepParent --norsrc "$APP" "$OUT/AntiSwipe.zip"

# The page and the app's updates read these two, so both always serve this build.
mkdir -p build site/downloads
cp "$OUT/AntiSwipe.zip" build/AntiSwipe.zip
cp "$OUT/AntiSwipe.zip" site/downloads/AntiSwipe.zip

# A copy to run from the project. The synced folder may tag it afterwards, which
# strict verification objects to but running does not care about; the zip above
# is the signed one.
rm -rf build/AntiSwipe.app
ditto "$APP" build/AntiSwipe.app

cat > site/version.json <<JSON
{
  "version": "$VERSION",
  "zip": "https://raw.githubusercontent.com/Myusernameisnotavaliable/AntiSwipe/main/site/downloads/AntiSwipe.zip",
  "notes": "Locks page swipes, the gestures between desktops and Mission Control - including F3 - the moment you switch it on. No permission, and it holds while the app is closed."
}
JSON

echo "Done: build/AntiSwipe.app, build/AntiSwipe.zip, site/version.json and site/downloads/AntiSwipe.zip (version $VERSION)"
