#!/bin/sh
# Builds "Crimpdeq Live.app" in .ports, signed for this Mac only. macOS ends an
# app that uses Bluetooth without the usage description of a bundle. Needs
# blood 0.0.25 on the PATH.
set -eu
cd "$(dirname "$0")/.."
app=".ports/Crimpdeq Live.app"
version=$(sed -n 's/^    version: "\(.*\)"$/\1/p' live/package.blood)
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
blood build live.main -o "$app/Contents/MacOS/live"
sips -s format icns ../macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_512.png \
  --out "$app/Contents/Resources/AppIcon.icns" > /dev/null
cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key>
	<string>live</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>com.crimpdeq.live</string>
	<key>CFBundleName</key>
	<string>Crimpdeq Live</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$version</string>
	<key>NSBluetoothAlwaysUsageDescription</key>
	<string>Connects to your Crimpdeq to show the force.</string>
	<key>NSHighResolutionCapable</key>
	<true/>
</dict>
</plist>
EOF
codesign --force --sign - "$app"
echo "$PWD/$app"
