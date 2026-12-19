#!/bin/zsh
# Builds "Frame Drop.app" into ~/Applications.
# With --zip, makes build/Frame-Drop.zip for a release instead, and leaves the installed app alone.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="1.0.1"  # shown in Frame Drop › About

OLDEST_MACOS="14.0"

if [[ "${1:-}" == "--zip" ]]; then
  rm -rf build/release
  APP="build/release/Frame Drop.app"
else
  APP="$HOME/Applications/Frame Drop.app"
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build

# Without a target, the app would only open on the version of macOS it was built on.
swiftc -O -swift-version 5 -parse-as-library -target "arm64-apple-macos$OLDEST_MACOS" -o build/FrameDrop Sources/*.swift
rm -f "$APP/Contents/MacOS/FrameDrop"
cp build/FrameDrop "$APP/Contents/MacOS/"

if [[ scripts/make-icon.swift -nt build/AppIcon.icns || Sources/DropIcon.swift -nt build/AppIcon.icns ]]; then
  swiftc -swift-version 5 -parse-as-library -o build/make-icon scripts/make-icon.swift Sources/DropIcon.swift
  build/make-icon build/AppIcon.iconset
  iconutil -c icns -o build/AppIcon.icns build/AppIcon.iconset
fi
cp build/AppIcon.icns "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Frame Drop</string>
  <key>CFBundleIdentifier</key><string>local.frame-drop</string>
  <key>CFBundleExecutable</key><string>FrameDrop</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>$OLDEST_MACOS</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Frame Drop sends files to your Steam Frame over the USB cable's network.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>Frame Drop reads the files you drop on it so it can send them to your Steam Frame.</string>
  <key>NSDesktopFolderUsageDescription</key><string>Frame Drop reads the files you drop on it so it can send them to your Steam Frame.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>Frame Drop reads the files you drop on it so it can send them to your Steam Frame.</string>
  <key>NSRemovableVolumesUsageDescription</key><string>Frame Drop reads the files you drop on it so it can send them to your Steam Frame.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
if [[ "${1:-}" == "--zip" ]]; then
  rm -f build/Frame-Drop.zip
  ditto -c -k --norsrc --keepParent "$APP" build/Frame-Drop.zip
  rm -rf build/release
  echo "Built: build/Frame-Drop.zip, version $VERSION"
else
  touch "$APP"  # so Finder and the Dock notice a new icon
  echo "Built: $APP, version $VERSION"
fi
