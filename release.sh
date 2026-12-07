#!/bin/zsh
# Builds a universal (Apple Silicon + Intel) Dock911.app and zips it into dist/ for a GitHub release.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --triple arm64-apple-macosx14.0
swift build -c release --triple x86_64-apple-macosx14.0

APP="dist/Dock911.app"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create .build/arm64-apple-macosx/release/Dock911 .build/x86_64-apple-macosx/release/Dock911 \
    -output "$APP/Contents/MacOS/Dock911"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"

ditto -c -k --keepParent "$APP" dist/Dock911.zip
echo "dist/Dock911.zip is ready"
