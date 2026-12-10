#!/bin/zsh
# Builds ScrollZone.app with just the Command Line Tools.
# Usage: ./build-app.sh [--open] [--install]   (--install copies to /Applications)
set -euo pipefail
cd "${0:A:h}"

open_after=0
install=0
for arg in "$@"; do
  case $arg in
    --open) open_after=1 ;;
    --install) install=1 ;;
  esac
done

app=build/ScrollZone.app
rm -rf $app
mkdir -p $app/Contents/MacOS $app/Contents/Resources

swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
  -o $app/Contents/MacOS/ScrollZone Sources/*.swift

cat > $app/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>ScrollZone</string>
  <key>CFBundleDisplayName</key><string>ScrollZone</string>
  <key>CFBundleIdentifier</key><string>local.scrollzone.ScrollZone</string>
  <key>CFBundleExecutable</key><string>ScrollZone</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - $app
echo "Built $app"

if (( install )); then
  pkill -x ScrollZone 2>/dev/null || true
  rm -rf /Applications/ScrollZone.app
  cp -R $app /Applications/
  app=/Applications/ScrollZone.app
  echo "Installed $app"
fi
(( open_after )) && open $app
exit 0
