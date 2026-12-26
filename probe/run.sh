set -u
S="$HOME/Library/Application Support/com.apple.wallpaper/Store/Index.plist"
mkdir -p build "$HOME/pics"
clang -fobjc-arc -framework Foundation -framework CoreGraphics scripts/virtual-display.m -o build/vd 2>&1 | grep error
swiftc probe/wall.swift -o build/wall 2>&1 | grep error; swiftc probe/watch.swift -o build/watch 2>&1 | grep error; build/wall make "$HOME/pics"
R="$HOME/pics/red.png"; G="$HOME/pics/green.png"
step() { echo "=== $*"; }
keys() { python3 -c 'import plistlib,sys; d=plistlib.load(open(sys.argv[1],"rb")); print("  spaces",[(k[:8],[x[:8] for x in v.get("Displays",{})]) for k,v in d["Spaces"].items()],"displays",[x[:8] for x in d["Displays"]])' "$S"; }
edit() { killall WallpaperAgent; python3 probe/edit.py "$S" "$@"; killall -9 WallpaperAgent 2>/dev/null; sleep 8; }
build/vd & v=$!; sleep 6
step "set"; build/wall set "$R" "$G"; keys
step "store without space entries"; edit spaces; build/wall show; keys
step "store without display entries"; build/wall set "$R" "$G" >/dev/null; edit displays; build/wall show; keys
step "store without either"; build/wall set "$R" "$G" >/dev/null; edit spaces displays; build/wall show; keys
step "macOS spaces forgotten"; build/wall set "$R" "$G" >/dev/null; keys; defaults delete com.apple.spaces; killall cfprefsd Dock; sleep 8; killall WallpaperAgent; sleep 8; build/wall show; keys
step "second display comes back with a new identity"; build/wall set "$R" "$G" >/dev/null; kill $v; sleep 5; build/vd 2 & v=$!; sleep 8; build/wall show; keys
step "same, set again"; build/wall set "$R" "$G"
step "screens without NSApplication"; build/watch & w=$!; sleep 5; kill $v; wait $w
