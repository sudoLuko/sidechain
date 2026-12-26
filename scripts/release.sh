#!/bin/bash
# Builds a distributable copy of the app: universal binary, Developer ID signature with
# the hardened runtime, notarized by Apple, stapled, zipped for a GitHub release.
#
# The app's name, bundle ID and version are read from Support/Info.plist.
#
# SIGN_IDENTITY   codesigning identity (name or hash). Default "Developer ID Application".
# NOTARY_PROFILE  keychain profile made with `xcrun notarytool store-credentials`.
#                 Default "notary".
# NOTARIZE=0      stop after signing (the zip will not pass Gatekeeper on other Macs).
set -euo pipefail
cd "$(dirname "$0")/.."

plist() { /usr/libexec/PlistBuddy -c "Print :$1" Support/Info.plist; }
NAME="$(plist CFBundleName)"
EXECUTABLE="$(plist CFBundleExecutable)"
BUNDLE_ID="$(plist CFBundleIdentifier)"
VERSION="$(plist CFBundleShortVersionString)"
IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"
PROFILE="${NOTARY_PROFILE:-notary}"

OUT="build/release"
APP="$OUT/$NAME.app"
ZIP="$OUT/$NAME-$VERSION.zip"

echo "==> Building $NAME $VERSION ($BUNDLE_ID), arm64 + x86_64"
swift build -c release --arch arm64 --arch x86_64 --product "$EXECUTABLE"
BINARY=".build/apple/Products/Release/$EXECUTABLE"

rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS"
cp "$BINARY" "$APP/Contents/MacOS/$EXECUTABLE"
# The debug symbols hold the full paths of the files on the Mac that built them.
strip -S "$APP/Contents/MacOS/$EXECUTABLE"
if strings -a - "$APP/Contents/MacOS/$EXECUTABLE" | grep -F "$HOME"; then
    echo "The binary still contains paths from this Mac (above). Stopping." >&2
    exit 1
fi
cp Support/Info.plist "$APP/Contents/Info.plist"
if [ -d Support/Resources ]; then
    mkdir -p "$APP/Contents/Resources"
    cp -R Support/Resources/. "$APP/Contents/Resources/"
fi

echo "==> Signing with: $IDENTITY"
# Extended attributes (Finder info, provenance) break strict signature verification.
xattr -cr "$APP"
codesign --force --options runtime --timestamp --sign "$IDENTITY" --identifier "$BUNDLE_ID" "$APP"
codesign --verify --strict --deep "$APP"
lipo -archs "$APP/Contents/MacOS/$EXECUTABLE"

ditto -c -k --keepParent "$APP" "$ZIP"

if [ "${NOTARIZE:-1}" = "0" ]; then
    echo "==> Skipped notarization. Signed only: $ZIP"
    exit 0
fi

echo "==> Notarizing (keychain profile: $PROFILE)"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait

echo "==> Stapling the ticket and re-zipping"
xcrun stapler staple "$APP"
rm "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "==> Gatekeeper check"
spctl -a -vv "$APP"

echo "==> Done: $ZIP"
shasum -a 256 "$ZIP"
