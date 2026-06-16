#!/bin/bash
# Bundles the swift-build executable into a double-clickable .app.
set -euo pipefail

cd "$(dirname "$0")"
swift build -c release

APP="AutoResumeDashboard.app"
BIN="$(swift build -c release --show-bin-path)/AutoResumeDashboard"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/AutoResumeDashboard"
if [ -f AutoResumeDashboard.icns ]; then
  cp AutoResumeDashboard.icns "$APP/Contents/Resources/AppIcon.icns"
fi

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>                  <string>AutoResumeDashboard</string>
  <key>CFBundleDisplayName</key>           <string>Auto-Resume Dashboard</string>
  <key>CFBundleIdentifier</key>            <string>com.autoresume.dashboard</string>
  <key>CFBundleVersion</key>               <string>1</string>
  <key>CFBundleShortVersionString</key>    <string>0.1.0</string>
  <key>CFBundleExecutable</key>            <string>AutoResumeDashboard</string>
  <key>CFBundleIconFile</key>              <string>AppIcon</string>
  <key>CFBundlePackageType</key>           <string>APPL</string>
  <key>LSMinimumSystemVersion</key>        <string>13.0</string>
  <key>LSUIElement</key>                   <false/>
  <key>NSHighResolutionCapable</key>       <true/>
  <key>NSAppleEventsUsageDescription</key>
  <string>Auto-Resume Dashboard reads Terminal tab titles to let you enroll sessions.</string>
</dict>
</plist>
PLIST

echo "Bundled: $(pwd)/$APP"
