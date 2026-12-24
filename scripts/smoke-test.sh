#!/bin/bash
# CI only: opens the built app with an image, sets the wallpaper, and takes screenshots.
# It changes this Mac's desktop picture and Mural's saved data.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -n "${CI:-}" ]] || { echo "This changes your desktop picture; it is meant for CI."; exit 1; }

shots=build/screenshots
data="$HOME/Library/Application Support/Mural"
mkdir -p "$shots"
image="$(find '/System/Library/Desktop Pictures' /System/Library/CoreServices -maxdepth 2 \( -name '*.heic' -o -name '*.jpg' \) -size +200k | head -1)"
mkdir -p build/sample
sips -s format jpeg "$image" --out build/sample/Sample.jpg >/dev/null

open -a "$PWD/build/Mural.app" build/sample/Sample.jpg build/sample
sleep 8
pgrep -x Mural
screencapture -x "$shots/1-editor.png"

osascript -e 'tell application "System Events" to tell process "Mural" to click menu item "Set Wallpaper" of menu "Wallpaper" of menu bar 1'
sleep 6
osascript -e 'tell application "System Events" to tell process "Mural" to keystroke "w" using command down'
sleep 3
screencapture -x "$shots/2-desktop.png"
pgrep -x Mural   # still running in the menu bar

ls -R "$data"
test -n "$(find "$data/Wallpapers" -name 'Display 1.*')"
grep -q 'Sample.jpg' "$data/state.json"
ps -o rss=,%cpu= -p "$(pgrep -x Mural)"
osascript -e 'tell application "Mural" to quit'
for f in "$shots"/*.png; do  # TEMPORARY: view screenshots from the log
  sips -s format jpeg -s formatOptions 60 -Z 1400 "$f" --out build/s.jpg >/dev/null; echo "SHOT-BEGIN $(basename "$f" .png)"; base64 -b 200 -i build/s.jpg; echo SHOT-END
done
