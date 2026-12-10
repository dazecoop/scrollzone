#!/bin/zsh
# Builds ScrollZone.app and packs it into build/ScrollZone-<version>.dmg with an
# Applications shortcut, so installing is a drag across.
# Usage: ./make-dmg.sh
set -euo pipefail
cd "${0:A:h}"

./build-app.sh
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" build/ScrollZone.app/Contents/Info.plist)

staging=$(mktemp -d)/ScrollZone
mkdir -p "$staging"
cp -R build/ScrollZone.app "$staging/"
ln -s /Applications "$staging/Applications"

dmg=build/ScrollZone-$version.dmg
rm -f "$dmg"
hdiutil create -volname "ScrollZone $version" -srcfolder "$staging" -fs HFS+ -format UDZO -ov "$dmg" >/dev/null
echo "Built $dmg"
