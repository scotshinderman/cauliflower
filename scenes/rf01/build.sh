#!/bin/sh
# Usage: sh build.sh OUTPUT_DIR [spin.bin] [fine.bin] [reference-dir]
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
if [ "$viewerGrid" = 192 ]; then
    cp "$out/fine.metal" "$app/Resources/all.metal"
else
    cp "$out/all.metal" "$app/Resources/"
fi
for target in solve viewer; do
    grid=96
    if [ "$target" = viewer ]; then grid=$viewerGrid; fi
    clang++ -DRF_N="$grid" -I"$here/../../src" -std=c++17 -fobjc-arc -O3 -framework Metal -framework Cocoa "$here/$target.mm" -o "$out/$target"
done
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
