#!/bin/bash
# Builds Sidechain in release mode and assembles an app bundle in build/ for local use.
# For a distributable, notarized build use scripts/release.sh.
# Adapted from mic-pause by Ruan Martinelli (MIT).
#
# SIGN_IDENTITY: a codesigning identity (name or hash). Default "-" = ad-hoc.
# The app needs no privacy permissions, so an ad-hoc signature is enough.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

APP="build/Sidechain.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Sidechain "$APP/Contents/MacOS/Sidechain"
cp Support/Info.plist "$APP/Contents/Info.plist"
# Lets the history file tell local builds apart.
if COMMIT="$(git describe --always --dirty --exclude '*' 2>/dev/null)"; then
  /usr/libexec/PlistBuddy -c "Add :SidechainCommit string $COMMIT" "$APP/Contents/Info.plist"
fi
mkdir -p "$APP/Contents/Resources"
cp -R Support/Resources/. "$APP/Contents/Resources/"

# Extended attributes (Finder info, provenance) break strict signature verification.
xattr -cr "$APP"
IDENTITY="${SIGN_IDENTITY:--}"
codesign --force --sign "$IDENTITY" --identifier com.sudoluko.sidechain "$APP"
codesign --verify --strict "$APP"

echo "Built $APP (signed with: $IDENTITY)"
