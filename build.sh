#!/bin/bash
# Builds "NotchDeck.app" in build/. Needs the Apple Command Line Tools: xcode-select --install
set -euo pipefail
cd "$(dirname "$0")"
VERSION="0.45"
APP="build/NotchDeck.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>it.rocco.notchdeck</string>
  <key>CFBundleName</key><string>NotchDeck</string>
  <key>CFBundleExecutable</key><string>NotchDeck</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>it</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSCalendarsFullAccessUsageDescription</key><string>NotchDeck shows your next meetings.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>NotchDeck shows, adds and completes your reminders.</string>
  <key>NSLocationUsageDescription</key><string>NotchDeck shows the weather where you are.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>NotchDeck shows the weather where you are.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>NotchDeck saves the files made by the Shelf tools in Downloads.</string>
  <key>NSAppleEventsUsageDescription</key><string>NotchDeck connects your VPN, brings your terminal windows to the front and syncs your notes with the Notes app, shows what Music, Spotify or VLC is playing, reads the unread mail in Mail and marks it as read, finds the mail exchanged with the people of a meeting when you prepare it, switches the dark theme, and counts and empties the Trash through Finder.</string>
</dict></plist>
PLIST
# A failing test stops here, so nothing is built or released.
bash test.sh
# Translation exists from macOS 15: weak-linked, so the app still starts on 14.
xcrun swiftc -swift-version 5 -O -target arm64-apple-macos14.0 -Xlinker -weak_framework -Xlinker Translation Sources/*.swift -o "$APP/Contents/MacOS/NotchDeck"
# Ad-hoc signing ties the identity to the binary hash, so every build would lose the Privacy permissions: tie it to the bundle id.
codesign --force --sign - --requirements '=designated => identifier "it.rocco.notchdeck"' "$APP"
echo "Built: $PWD/$APP"
