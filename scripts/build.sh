#!/bin/bash
# Builds build/Mural.app (Apple silicon only). Usage: scripts/build.sh [version]
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:-1.0.0}"
app=build/Mural.app

swift build -c release --arch arm64 --product Mural
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --arch arm64 --show-bin-path)/Mural" "$app/Contents/MacOS/Mural"
strip -x "$app/Contents/MacOS/Mural"
sed "s/VERSION/$version/" Resources/Info.plist > "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
# Set SIGN_IDENTITY to a "Developer ID Application" certificate to sign for distribution.
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$app"
echo "Built $app"
