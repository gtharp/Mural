#!/bin/bash
# CI only: runs the built app on two displays, sets the wallpaper, unplugs and replugs the second
# display, and takes screenshots. It changes this Mac's desktop picture and Mural's saved data.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -n "${CI:-}" ]] || { echo "This changes your desktop picture; it is meant for CI."; exit 1; }

shots="$PWD/build/screenshots"
data="$HOME/Library/Application Support/Mural"
mkdir -p "$shots" build/sample

shoot() { screencapture -x "$shots/$1-main.png" "$shots/$1-second.png"; }
menu() { osascript -e "tell application \"System Events\" to tell process \"Mural\" to click menu item \"$2\" of menu \"$1\" of menu bar 1"; }
windows() { osascript -e 'tell application "System Events" to count windows of process "Mural"'; }
plug() { build/virtual-display & display=$!; sleep 6; }
# Waits until wallpaper has been rendered for exactly $1 displays.
expect() {
  for _ in $(seq 1 30); do
    count="$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["files"]))' "$data/state.json" 2>/dev/null || echo none)"
    [[ "$count" == "$1" ]] && { echo "OK: wallpaper set on $1 display(s)"; return; }
    sleep 1
  done
  echo "error: expected wallpaper on $1 display(s), found $count"; exit 1
}

clang -fobjc-arc -framework Foundation -framework CoreGraphics scripts/virtual-display.m -o build/virtual-display
image="$(find '/System/Library/Desktop Pictures' /System/Library/CoreServices -maxdepth 2 \( -name '*.heic' -o -name '*.jpg' \) -size +200k | head -1)"
sips -s format jpeg "$image" --out build/sample/Sample.jpg >/dev/null

plug
finish() { kill $display 2>/dev/null || true
for f in "$shots"/*.png; do  # TEMPORARY: view screenshots from the log
  sips -s format jpeg -s formatOptions 60 -Z 1400 "$f" --out build/s.jpg >/dev/null; echo "SHOT-BEGIN $(basename "$f" .png)"; base64 -b 200 -i build/s.jpg; echo SHOT-END
done; }
trap finish EXIT
open -a "$PWD/build/Mural.app" build/sample/Sample.jpg build/sample
sleep 8
shoot 1-editor

menu Wallpaper "Set Wallpaper"
expect 2
menu File Close
sleep 2
[[ "$(windows)" == 0 ]] || { echo "error: the window did not close"; exit 1; }
shoot 2-desktop

kill $display
expect 1
plug
expect 2
sleep 2
shoot 3-replugged

pgrep -x Mural >/dev/null || { echo "error: Mural is not running"; exit 1; }
ps -o rss=,%cpu= -p "$(pgrep -x Mural)"
osascript -e 'tell application "Mural" to quit'
