#!/bin/bash
# Builds dist/AirCursor.app and dist/AirCursor.dmg. Xcode is not needed, only the Command Line Tools.
# UNIVERSAL=1 also covers Intel Macs, but that one does need Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
flags=(-c release --product AirCursor)
if [ "${UNIVERSAL:-0}" = 1 ]; then flags+=(--arch arm64 --arch x86_64); fi
swift build "${flags[@]}"
bin="$(swift build "${flags[@]}" --show-bin-path)/AirCursor"
app=dist/AirCursor.app
rm -rf dist
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/AirCursor"
cp scripts/Info.plist "$app/Contents/Info.plist"
cp scripts/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
mkdir dist/dmg
cp -R "$app" dist/dmg/
ln -s /Applications dist/dmg/Applications
hdiutil create -quiet -volname AirCursor -srcfolder dist/dmg -format UDZO dist/AirCursor.dmg
rm -rf dist/dmg
echo "Ready: $PWD/dist/AirCursor.dmg"
