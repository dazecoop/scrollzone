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

# App icon: Resources/AppIcon.png (1024 px) → AppIcon.icns
iconset=build/AppIcon.iconset
rm -rf $iconset && mkdir -p $iconset
for size in 16 32 128 256 512; do
  sips -z $size $size Resources/AppIcon.png --out $iconset/icon_${size}x${size}.png >/dev/null
  sips -z $((size * 2)) $((size * 2)) Resources/AppIcon.png --out $iconset/icon_${size}x${size}@2x.png >/dev/null
done
iconutil -c icns $iconset -o $app/Contents/Resources/AppIcon.icns

cat > $app/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>ScrollZone</string>
  <key>CFBundleDisplayName</key><string>ScrollZone</string>
  <key>CFBundleIdentifier</key><string>local.scrollzone.ScrollZone</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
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

# Stable identity if ./make-signing-identity.sh has been run (keeps Accessibility
# permission across rebuilds); ad-hoc otherwise.
kc=$PWD/.signing/signing.keychain-db
if [[ -f $kc ]]; then
  security unlock-keychain -p scrollzone-local $kc
  id=$(security find-identity -p codesigning $kc | awk '/ScrollZone Local Signing/ {print $2; exit}')
  codesign --force --keychain $kc --sign $id $app
else
  echo "warning: ad-hoc signing; run ./make-signing-identity.sh to keep Accessibility across rebuilds"
  codesign --force --sign - $app
fi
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
