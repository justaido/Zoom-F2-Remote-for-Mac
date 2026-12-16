#!/bin/bash
# Builds the app and zips it for a GitHub Release: build/F2-Remote-for-Mac-<version>.zip
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh
V=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "build/F2 Remote.app/Contents/Info.plist")
ZIP="build/F2-Remote-for-Mac-$V.zip"
rm -f "$ZIP"
ditto -c -k --norsrc --noextattr --keepParent "build/F2 Remote.app" "$ZIP"
shasum -a 256 "$ZIP"
echo "Packaged: $ZIP"
