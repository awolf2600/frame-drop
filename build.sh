#!/bin/zsh
# Builds "Frame Drop.app" into ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="1.0"  # shown in Frame Drop › About

APP="$HOME/Applications/Frame Drop.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build

swiftc -O -swift-version 5 -parse-as-library -o build/FrameDrop Sources/*.swift
rm -f "$APP/Contents/MacOS/FrameDrop"
cp build/FrameDrop "$APP/Contents/MacOS/"

if [[ make-icon.swift -nt build/AppIcon.icns || Sources/DropIcon.swift -nt build/AppIcon.icns ]]; then
  swiftc -swift-version 5 -parse-as-library -o build/make-icon make-icon.swift Sources/DropIcon.swift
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
  <key>LSMinimumSystemVersion</key><string>14.0</string>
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
touch "$APP"  # so Finder and the Dock notice a new icon
echo "Built: $APP"
