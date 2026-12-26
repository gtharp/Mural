set -u
sw_vers
S="$HOME/Library/Application Support/com.apple.wallpaper/Store/Index.plist"
mkdir -p build "$HOME/pics"
clang -fobjc-arc -framework Foundation -framework CoreGraphics scripts/virtual-display.m -o build/vd
swiftc probe/wall.swift -o build/wall 2>&1 | grep error; build/wall make "$HOME/pics"
dump() { python3 - "$S" <<'P'
import plistlib,sys
def show(o,ind=2):
    if isinstance(o,dict):
        for k,v in o.items():
            if isinstance(v,(dict,list)): print(' '*ind+str(k)+':'); show(v,ind+2)
            else: print(' '*ind+str(k)+' = '+conv(v))
    elif isinstance(o,list):
        for v in o: show(v,ind+1)
    else: print(' '*ind+conv(o))
def conv(v):
    if isinstance(v,bytes):
        try: return 'DATA '+repr(plistlib.loads(v))[:300]
        except Exception: return 'bytes %d'%len(v)
    return repr(v)
try: show(plistlib.load(open(sys.argv[1],'rb')))
except Exception as e: print('no store',e)
P
}
step() { echo "=== $*"; }
build/vd & v=$!; sleep 6
step "initial"; build/wall show
step "set red/green"; build/wall set "$HOME/pics/red.png" "$HOME/pics/green.png"; dump
step "kill agent"; killall WallpaperAgent; sleep 8; build/wall show
step "kill agent and Dock"; killall Dock WallpaperAgent; sleep 10; build/wall show
step "replug second display"; kill $v; sleep 6; build/wall show; build/vd & v=$!; sleep 8; build/wall show
step "agent restarts while second display is missing, then it returns"; kill $v; sleep 6; killall WallpaperAgent; sleep 8; build/wall show; build/vd & v=$!; sleep 8; build/wall show; dump
step "files deleted, agent restarts"; build/wall set "$HOME/pics/red.png" "$HOME/pics/green.png"; mv "$HOME/pics/green.png" "$HOME/pics/x.png"; killall WallpaperAgent; sleep 8; build/wall show; mv "$HOME/pics/x.png" "$HOME/pics/green.png"
step "same path set again after that"; build/wall set "$HOME/pics/red.png" "$HOME/pics/green.png"
kill $v
