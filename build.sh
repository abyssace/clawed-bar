#!/bin/sh
# Builds ClawdBar.app and installs it to ~/Applications
set -e
cd "$(dirname "$0")"
APP=build/ClawdBar.app
rm -rf build && mkdir -p "$APP/Contents/MacOS"
swiftc -O -o "$APP/Contents/MacOS/ClawdBar" Sources/*.swift -framework AppKit
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>ClawdBar</string>
<key>CFBundleIdentifier</key><string>local.clawdbar</string>
<key>CFBundleExecutable</key><string>ClawdBar</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>12.0</string>
</dict></plist>
PLIST
# Permission answers rely on this signature; "runtime" keeps other programs from loading code into the app.
codesign -s - --force --options runtime "$APP" >/dev/null 2>&1 || { echo "Could not sign $APP"; exit 1; }
mkdir -p ~/Applications
rm -rf ~/Applications/ClawdBar.app && cp -R "$APP" ~/Applications/
echo "Built ~/Applications/ClawdBar.app"
