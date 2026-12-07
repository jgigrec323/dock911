#!/bin/zsh
# Builds Dock911.app and installs it in ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="build/Dock911.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Dock911 "$APP/Contents/MacOS/Dock911"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# A fixed local certificate keeps the app's identity across builds, so macOS remembers
# its Screen Recording and Accessibility permissions. Falls back to ad-hoc without it.
if security find-identity -p codesigning | grep -q "Dock911 Local Signing"; then
    codesign --force --sign "Dock911 Local Signing" "$APP"
else
    codesign --force --sign - "$APP"
fi

# Quit the running copy without bringing Apple's Dock back: the new copy takes over straight away.
pkill -USR1 -x Dock911 2>/dev/null && sleep 1 || true

mkdir -p ~/Applications
rm -rf ~/Applications/Dock911.app
cp -R "$APP" ~/Applications/Dock911.app
open ~/Applications/Dock911.app
echo "Dock911 installed in ~/Applications"
