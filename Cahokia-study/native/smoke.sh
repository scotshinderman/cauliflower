#!/bin/sh
# Run offscreen to prevent interaction changing the selected output mid-test.
set -eu
app=${1:-/var/tmp/cahokia-native/Cahokia-study/native/Cahokia.app}
dest=${2:-"$HOME/Downloads/Cahokia-study/Viewer"}
mkdir -p "$dest"
CAHOKIA_SMOKE="$dest" "$app/Contents/MacOS/Cahokia"
python3 - "$dest/full.png" "$HOME/Downloads/Cahokia-study/partial.png" <<'PY'
import subprocess,sys
def pixels(path):
    return subprocess.check_output(['ffmpeg','-v','error','-i',path,'-pix_fmt','rgb24','-f','rawvideo','-'])
if pixels(sys.argv[1])!=pixels(sys.argv[2]):
    sys.exit("Viewer RGB differs from 50% reference")
print('Viewer RGB matches 50% reference')
PY
