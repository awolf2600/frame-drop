#!/bin/zsh
# Builds "usb2frame.app" into ~/Applications.
# With --zip, makes build/usb2frame.zip for a release instead, and leaves the installed app alone.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="1.6"  # shown in usb2frame › About

OLDEST_MACOS="14.0"
# Check for Updates only accepts versions signed with the private half of this key. It's kept outside the project.
UPDATE_KEY="b7Ix39OXrJa78sC3HD1ievm8H9Wq9fsff5tGaz1DJ+g="
UPDATE_FEED="https://github.com/awolf2600/usb2frame/releases/latest/download/appcast.xml"

if [[ "${1:-}" == "--zip" ]]; then
  rm -rf build/release
  APP="build/release/usb2frame.app"
else
  APP="$HOME/Applications/usb2frame.app"
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks" build
scripts/get-sparkle.sh

# Without a target, the app would only open on the version of macOS it was built on.
swiftc -O -swift-version 5 -parse-as-library -target "arm64-apple-macos$OLDEST_MACOS" \
  -F build/sparkle -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -o build/usb2frame Sources/*.swift
rm -f "$APP/Contents/MacOS/usb2frame"
cp build/usb2frame "$APP/Contents/MacOS/"

if [[ scripts/make-icon.swift -nt build/AppIcon.icns || Sources/DropIcon.swift -nt build/AppIcon.icns ]]; then
  swiftc -swift-version 5 -parse-as-library -o build/make-icon scripts/make-icon.swift Sources/DropIcon.swift
  build/make-icon build/AppIcon.iconset
  iconutil -c icns -o build/AppIcon.icns build/AppIcon.iconset
fi
cp build/AppIcon.icns "$APP/Contents/Resources/"

SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
rm -rf "$SPARKLE"
ditto --arch arm64 build/sparkle/Sparkle.framework "$SPARKLE"
rm -rf "$SPARKLE"/{,Versions/B/}{XPCServices,Headers,PrivateHeaders,Modules}  # only for sandboxed apps and for building
cp build/sparkle/LICENSE "$APP/Contents/Resources/Sparkle license.txt"

# The bundle ID is from before the rename. Keeping it lets earlier copies update to this one, and keeps
# their settings, the Finder item and the Local Network permission.
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>usb2frame</string>
  <key>CFBundleIdentifier</key><string>local.frame-drop</string>
  <key>CFBundleExecutable</key><string>usb2frame</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>SUFeedURL</key><string>$UPDATE_FEED</string>
  <key>SUPublicEDKey</key><string>$UPDATE_KEY</string>
  <key>SURequireSignedFeed</key><true/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SUEnableAutomaticChecks</key><false/>
  <key>SUAllowsAutomaticUpdates</key><false/>
  <key>SUEnableSystemProfiling</key><false/>
  <key>LSMinimumSystemVersion</key><string>$OLDEST_MACOS</string>
  <key>NSServices</key>
  <array>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Send to Steam Frame</string></dict>
      <key>NSMessage</key><string>sendToFrame</string>
      <key>NSPortName</key><string>usb2frame</string>
      <key>NSSendFileTypes</key><array><string>public.item</string></array>
    </dict>
  </array>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>usb2frame sends files to your Steam Frame over the USB cable's network.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>usb2frame reads the files you drop on it so it can send them to your Steam Frame.</string>
  <key>NSDesktopFolderUsageDescription</key><string>usb2frame reads the files you drop on it so it can send them to your Steam Frame.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>usb2frame reads the files you drop on it so it can send them to your Steam Frame.</string>
  <key>NSRemovableVolumesUsageDescription</key><string>usb2frame reads the files you drop on it so it can send them to your Steam Frame.</string>
</dict>
</plist>
PLIST

for part in "$SPARKLE"/Versions/B/{Autoupdate,Updater.app} "$SPARKLE" "$APP"; do codesign --force --sign - "$part"; done
if [[ "${1:-}" == "--zip" ]]; then
  rm -f build/usb2frame.zip
  ditto -c -k --norsrc --keepParent "$APP" build/usb2frame.zip
  rm -rf build/release
  echo "Built: build/usb2frame.zip, version $VERSION"
else
  touch "$APP"  # so Finder and the Dock notice a new icon
  echo "Built: $APP, version $VERSION"
fi
