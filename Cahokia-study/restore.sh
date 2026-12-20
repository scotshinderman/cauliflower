#!/bin/sh
# Run from any directory. The tracked graph and HIP are read-only inputs.
set -eu
mode=${1:---viewer}
case "$mode" in
    --inventory|--viewer|--full) ;;
    *) echo "Usage: sh restore.sh [--inventory|--viewer|--full]" >&2; exit 2 ;;
esac
cd "$(dirname "$0")/native"
export PYTHONDONTWRITEBYTECODE=1
study="$HOME/Downloads/Cahokia-study"
root="$study/Billowy"
hip="$HOME/Downloads/basic_billowy_cloud.hip"
build=/var/tmp/cahokia-recovery
bin="$build/Cahokia-study/native"
H=${HOUDINI_RESOURCES:-/Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources}
export HOUDINI_RESOURCES="$H"
hython="$H/bin/hython"
fail() { echo "$*" >&2; exit 1; }
[ -r "$hip" ] || fail "Missing $hip"
python3 ../hip_inventory.py
python3 build_network.py "$study/basic_billowy_cloud.txt" > "$study/Billowy.json.tmp"
mv "$study/Billowy.json.tmp" "$study/Billowy.json"
cmp Billowy.json "$study/Billowy.json" || fail "Inventory differs from tracked native/Billowy.json. Check the HIP version."
echo "Verified 28-node graph in $study"
[ "$mode" != --inventory ] || exit 0

[ -x "$hython" ] || fail "Set HOUDINI_RESOURCES to the Houdini Resources directory."
if [ "$mode" = --full ]; then
    command -v ffmpeg >/dev/null || fail "Full reports require ffmpeg"
fi
# A separate single-configuration tree leaves any Xcode builds alone.
cmake -S ../.. -B "$build" -G "Unix Makefiles" -DCAHOKIA=ON -DCMAKE_BUILD_TYPE=Release
cmake --build "$build" -j4 --target Cahokia shape_probe mountain_run billowy_preview hero_measure cahokia_tests
"$bin/cahokia_tests"
mkdir -p "$root/corrected-chain/chain"
if [ "$mode" = --full ]; then
    "$hython" capture_billowy.py "$root/reference"
elif [ ! -s "$root/reference/cloudclip5.vdb" ]; then
    "$hython" capture_billowy.py "$root/reference" --clip-only
fi
chain="$root/corrected-chain/chain"
if [ ! -s "$chain/profile1.vdb" ]; then
    "$bin/billowy_run" profile1 "$root/reference/cloudclip5.vdb" "$chain/profile1.tmp.vdb"
    mv "$chain/profile1.tmp.vdb" "$chain/profile1.vdb"
fi
echo "Seed input ready. Open $bin/Cahokia.app for the seeded viewer."
if [ ! -s "$study/Basic/reference.vdb" ] || [ ! -s "$study/Basic/mountain1.points" ] || [ ! -s "$study/Basic/cloudshapegenerate1.points" ]; then
    "$hython" capture.py "$study/Basic" "$hip"
fi
for file in basis.bin NOISE_TYPE_CDF.txt DESIRED_CDF.txt; do
    if [ ! -s "$study/Mountain/reference/$file" ]; then
        sh setup_mountain.sh
        break
    fi
done
python3 shape_replay.py --bin-dir "$bin" --hython "$hython" --refresh --vdb
[ "$mode" = --full ] || exit 0

# Full mode also rebuilds the two chains used for the calibrated comparisons.
mkdir -p "$root/flow"
clang++ -O3 -DSIZEOF_VOID_P=8 -std=c++20 -I"$H/toolkit/include" -L"$H/../Libraries" \
    -Wl,-rpath,"$H/../Libraries" -lHoudiniUT export_flow.cpp -o "$build/export_flow"
"$build/export_flow" "$root/flow/basis.bin"
python3 compare_chain.py --bin-dir "$bin"
hero="$root/hero"
"$hython" capture_hero.py "$hero"
for stage in clips wisps finish; do
    "$bin/billowy_hero" "$stage" "$root" "$hero/chain"
done
"$bin/hero_measure" "$hero" > "$hero/metrics.csv"
for node in cloudclip1 cloudclip2 body volumenoisefog1 cloudwispynoise1 volumewrangle2 vdbcombine4 HERO_CLOUD; do
    "$bin/billowy_preview" --hero "$hero/reference/$node.vdb" "$hero/chain/$node.vdb"
done
python3 hero_report.py "$hero"
if [ -s "$root/seeded/42/Billowy/hero/chain/HERO_CLOUD.vdb" ]; then
    python3 seeded_chain.py --bin-dir "$bin" 42 --report-only
else
    python3 seeded_chain.py --bin-dir "$bin" 42
fi
echo "Reports in $root/{corrected-chain,hero,seeded/42}/comparison.html"
