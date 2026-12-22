#!/bin/sh
# Only preparation needs the installed Houdini SDK. Work in a fresh folder
# before replacing a working set of coefficients and reference points.
set -eu
cd "$(dirname "$0")"
h=${HOUDINI_RESOURCES:-/Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources}
dir=${1:-"$HOME/Downloads/Cahokia-study/Mountain/reference"}
hip=${2:-"$HOME/Downloads/basic_billowy_cloud.hip"}
work=$(mktemp -d /var/tmp/cahokia-probe.XXXXXX)
clang++ -DSIZEOF_VOID_P=8 -std=c++20 -I"$h/toolkit/include" -L"$h/../Libraries" \
    -Wl,-rpath,"$h/../Libraries" -lHoudiniUT export_basis.cpp -o "$work/export_basis"
"$h/bin/hython" capture_mountain.py "$work/reference" "$hip"
"$work/export_basis" "$work/reference/basis.bin"
mkdir -p "$dir"
cp "$work/reference/"* "$dir/"
