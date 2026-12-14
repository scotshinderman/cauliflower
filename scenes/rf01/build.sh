#!/bin/sh
# Usage: sh build.sh OUTPUT_DIR [spin.bin] [fine.bin] [reference-dir] [deck-dir]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
out=${1:-/var/tmp/cloudsim-$(id -u)/rf01}
mkdir -p "$out"
app="$out/RF01.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
python3 "$here/generate.py" > "$out/face.metal"
cat "$here/pressure.metal" "$out/face.metal" "$here/flow.metal" > "$out/all.metal"
{ echo '#define RF_N 192'; cat "$out/all.metal"; } > "$out/fine.metal"
clang++ -I"$here/../../src" -DRF_N=192 -std=c++17 -fobjc-arc -O3 -framework Metal -framework Cocoa "$here/solve.mm" -o "$out/solve192"
viewerGrid=96
if [ "${RF01_PAIR_FINE:-0}" = 1 ]; then viewerGrid=192; fi
cp "$out/all.metal" "$app/Resources/live.metal"
cp "$here/deck.metal" "$app/Resources/"
for width in 96 192; do
    clang++ -DRF_N="$width" -I"$here/../../src" -std=c++17 -fobjc-arc -O3 -c "$here/live.mm" -o "$out/live$width.o"
done
clang++ -I"$here/../../src" -std=c++17 -fobjc-arc -O3 -framework Metal -framework Cocoa "$here/solve.mm" -o "$out/solve"
clang++ -DRF_N="$viewerGrid" -I"$here/../../src" -std=c++17 -fobjc-arc -O3 -framework Metal -framework Cocoa -framework AVFoundation -framework CoreVideo -framework CoreMedia "$here/Studio.mm" "$here/DeckRenderer.mm" "$here/viewer.mm" "$here/RunPanel.mm" "$here/Canvas.mm" "$out/live96.o" "$out/live192.o" -o "$out/viewer"
cp "$out/viewer" "$app/MacOS/RF01"
if [ -n "${2:-}" ]; then
    cp "$2" "$app/Resources/spin.bin"
fi
if [ -n "${3:-}" ]; then
    cp "$3" "$app/Resources/fine.bin"
fi
if [ -n "${4:-}" ]; then
    mkdir -p "$app/Resources/reference"
    cp "$4"/*.png "$app/Resources/reference/"
fi
if [ -n "${5:-}" ]; then
    mkdir -p "$app/Resources/deck"
    cp "$5"/*.png "$app/Resources/deck/"
fi
bundle=local.cauliflower.rf01
if [ -n "${3:-}" ]; then bundle=local.cauliflower.rf01.comparison; fi
if [ "$viewerGrid" = 192 ]; then bundle=local.cauliflower.rf01.inversion; fi
cat > "$app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$bundle</string>
<key>CFBundleExecutable</key><string>RF01</string>
<key>CFBundleName</key><string>RF01</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$out/RF01.app"
codesign --verify "$out/RF01.app"
