#!/bin/bash
# Regenerates Support/Resources/AppIcon.icns from Tools/make-icon.swift.
set -euo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
swift Tools/make-icon.swift "$TMP/AppIcon.iconset"
mkdir -p Support/Resources
iconutil -c icns "$TMP/AppIcon.iconset" -o Support/Resources/AppIcon.icns
cp "$TMP/AppIcon.iconset/icon_512x512.png" "$TMP/preview.png"
echo "Wrote Support/Resources/AppIcon.icns (preview: $TMP/preview.png)"
