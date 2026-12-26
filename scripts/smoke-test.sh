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
plug() { build/virtual-display "${1:-1}" & display=$!; sleep 6; }
# Sets each display's picture to the given files, in order, then lists what each display shows.
pictures() {
  osascript -l JavaScript - "$@" <<'JS'
ObjC.import('AppKit')
function run(files) {
  const space = $.NSWorkspace.sharedWorkspace, screens = $.NSScreen.screens, shown = []
  for (let i = 0; i < screens.count; i++) {
    const screen = screens.objectAtIndex(i)
    if (files[i]) space.setDesktopImageURLForScreenOptionsError($.NSURL.fileURLWithPath(files[i]), screen, $.NSDictionary.dictionary, null)
  }
  if (files.length) delay(2)
  for (let i = 0; i < screens.count; i++) shown.push(ObjC.unwrap(space.desktopImageURLForScreen(screens.objectAtIndex(i)).path))
  return shown.join('\n')
}
JS
}
# Waits up to $1 seconds until the two displays show two different pictures made by Mural.
expect_restored() {
  for _ in $(seq 1 "$1"); do
    [[ "$(pictures | grep -F "$data/Wallpapers/" | sort -u | wc -l | tr -d ' ')" == 2 ]] && { echo "OK: wallpaper restored ($2)"; return; }
    sleep 1
  done
  echo "error: not restored ($2):"; pictures; exit 1
}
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
trap 'kill $display 2>/dev/null || true' EXIT
open -a "$PWD/build/Mural.app" build/sample/Sample.jpg build/sample
sleep 8
shoot 1-editor
echo "Update menu item: $(osascript -e 'tell application "System Events" to tell process "Mural" to get name of menu items of menu "Mural" of menu bar 1')"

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
ps -o rss=,%cpu= -p "$(pgrep -ox Mural)"
osascript -e 'tell application "Mural" to quit'
sleep 2
launchctl print "gui/$(id -u)/io.github.gtharp.mural.restore" | grep -E 'state|program|runs|last exit' || echo "note: the login item isn't registered"

# macOS forgot which picture goes on which display, and Mural is closed.
mural="$PWD/build/Mural.app/Contents/MacOS/Mural"
first="$(pictures | head -1)"
pictures "$first" "$first"
"$mural" --restore & restore=$!
expect_restored 15 "same displays"
open -a "$PWD/build/Mural.app"
sleep 5
[[ "$(windows)" -ge 1 ]] || { echo "error: Mural did not open while restoring"; exit 1; }
osascript -e 'tell application "Mural" to quit'
kill $restore 2>/dev/null || true

# The second display came back with a new ID.
kill $display; sleep 4; plug 2
pictures
"$mural" --restore & restore=$!
expect_restored 40 "display with a new ID"
kill $restore

# A picture chosen elsewhere is left alone.
pictures "$PWD/build/sample/Sample.jpg" "$PWD/build/sample/Sample.jpg"
"$mural" --restore & restore=$!
sleep 8
kill $restore
[[ "$(pictures | grep -c Sample.jpg)" == 2 ]] || { echo "error: replaced a picture the user chose"; pictures; exit 1; }
echo "OK: a picture chosen elsewhere was left alone"
