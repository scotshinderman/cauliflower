#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
{ echo '#define RF_N 192'; echo '#define HYBRID 1'; cat "$here/../pressure.metal"; python3 "$here/../generate.py"; cat "$here/../flow.metal" "$here/hybrid.metal"; } > "$1/hybrid-all.metal"
clang++ -I"$here/.." -I"$here/../../../src" -std=c++17 -O3 -DRF_N=192 -fobjc-arc -framework Metal -framework Cocoa "$here/hybrid.mm" -o "$1/hybrid"
