#!/bin/sh
# Builds Lanyard.app in this folder. Run ./build.sh, then open Lanyard.app.
#
#   VERSION=0.2.0 ./build.sh      sets the version shown in Finder (default 0.1.0)
#   UNIVERSAL=1 ./build.sh       builds for both Apple silicon and Intel Macs
#   SIGN_ID="Apple Development: ..." ./build.sh
#                                 signs with your certificate, so macOS remembers calendar
#                                 access between builds. Without it, it asks again each time.
set -e
cd "$(dirname "$0")"
VERSION="${VERSION:-0.1.0}"

[ -z "$UNIVERSAL" ] || ARCHS="--arch arm64 --arch x86_64"
swift build -c release $ARCHS
BINARY="$(swift build -c release $ARCHS --show-bin-path)/Lanyard"

APP=Lanyard.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp "$BINARY" "$APP/Contents/MacOS/Lanyard"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Lanyard</string>
    <key>CFBundleIdentifier</key><string>work.pkab.lanyard</string>
    <key>CFBundleExecutable</key><string>Lanyard</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSCalendarsFullAccessUsageDescription</key><string>Lanyard counts down to your next meeting. Your calendar stays on this Mac.</string>
    <key>NSAppleEventsUsageDescription</key><string>Lanyard uses this to see the song that's on and to play, pause and skip.</string>
</dict>
</plist>
EOF
codesign --force --sign "${SIGN_ID:--}" "$APP"
echo "Built $APP $VERSION"
