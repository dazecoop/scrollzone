#!/bin/zsh
# Screenshots of the real window for the docs, with example data (--demo).
# The window opens offscreen and never takes focus, so this can run while you work.
# Writes build/shots/{light,dark}.png; scripts/compose.swift turns them into docs/*.png.
set -euo pipefail
cd "${0:A:h}/.."
bin=build/ScrollZone.app/Contents/MacOS/ScrollZone
[[ -x $bin ]] || ./build-app.sh
mkdir -p build/shots
swiftc -O scripts/windowid.swift -o build/windowid 2>/dev/null

for look in light dark; do
  extra=(); [[ $look == dark ]] && extra=(--dark)
  $bin --snapshot - --demo --live $extra 2>/dev/null &
  pid=$!
  sleep 2.5
  screencapture -x -o -l$(build/windowid $pid) build/shots/$look.png
  kill $pid
done
echo "build/shots/light.png build/shots/dark.png"
