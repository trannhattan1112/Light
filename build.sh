#!/bin/zsh
# Build "Light.app" và cài vào /Applications
set -e
cd "$(dirname "$0")"
VER=$(cat VERSION)
APP="build/Light.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -target arm64-apple-macos13.0 main.swift -o "$APP/Contents/MacOS/Light" \
  -framework Cocoa -framework IOKit -framework Carbon -framework ServiceManagement

cp icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Light</string>
  <key>CFBundleIdentifier</key><string>local.light.brightness</string>
  <key>CFBundleName</key><string>Light</string>
  <key>CFBundleDisplayName</key><string>Light</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>VERSION_PLACEHOLDER</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Để bật/tắt chế độ tối.</string>
</dict></plist>
EOF

sed -i '' "s/VERSION_PLACEHOLDER/$VER/" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"

pkill -x Light 2>/dev/null || true
rm -rf /Applications/Light.app ~/Applications/Light.app
ditto "$APP" /Applications/Light.app
echo "Đã cài: /Applications/Light.app (v$VER)"
