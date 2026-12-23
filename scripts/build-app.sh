#!/bin/bash
# Builds "F2 Remote.app" into ./build with the Swift toolchain only (no Xcode needed).
set -euo pipefail
cd "$(dirname "$0")/.."
# Universal binary (Apple silicon + Intel), built per architecture and joined with lipo.
# Works with the Command Line Tools alone; falls back to the native architecture.
BIN="build/F2Remote"
mkdir -p build
if swift build -c release --triple arm64-apple-macosx14.0 && swift build -c release --triple x86_64-apple-macosx14.0; then
  lipo -create -output "$BIN" \
    "$(swift build -c release --triple arm64-apple-macosx14.0 --show-bin-path)/F2Remote" \
    "$(swift build -c release --triple x86_64-apple-macosx14.0 --show-bin-path)/F2Remote"
else
  swift build -c release
  cp "$(swift build -c release --show-bin-path)/F2Remote" "$BIN"
fi
APP="build/F2 Remote.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Fonts"
cp "$BIN" "$APP/Contents/MacOS/F2Remote"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp LICENSE "$APP/Contents/Resources/LICENSE.txt"
cp Resources/Fonts/ObelMono.ttf Resources/Fonts/OFL.txt "$APP/Contents/Resources/Fonts/"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/" && /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"
# Ad-hoc signature: enough to run locally and to get the Bluetooth permission prompt.
codesign --force --deep --sign - "$APP"
echo "Built: $APP"
