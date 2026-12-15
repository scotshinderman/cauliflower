#!/bin/sh
# Usage: sh build.sh OUTPUT_DIR [spin.bin] [fine.bin] [reference-dir] [deck-dir]
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
out=${1:-/var/tmp/cloudsim-$(id -u)/rf01}
b="$out/cmake"
cmake -S "$root" -B "$b" -DCMAKE_BUILD_TYPE=Release -DRF01_OPENVDB=OFF \
  -DRF01_PAIR_FINE="${RF01_PAIR_FINE:-0}" -DRF01_SPIN="${2:-}" -DRF01_FINE="${3:-}" \
  -DRF01_REFERENCE="${4:-}" -DRF01_DECK="${5:-}"
cmake --build "$b" --target rf01 -j 3
bin="$b/scenes/rf01"
for file in solve solve192 face.metal all.metal fine.metal; do cp "$bin/$file" "$out/"; done
cp "$bin/RF01.app/Contents/MacOS/RF01" "$out/viewer"
ditto "$bin/RF01.app" "$out/RF01.app"
