#!/bin/sh
set -eu
cd "$(dirname "$0")"
out=$(mktemp -d /tmp/rf01-check.XXXXXX)
python3 generate.py > "$out/face.metal"
cp check.metal "$out/"
clang++ -std=c++17 -O2 -fobjc-arc -framework Metal -framework Foundation -I"${PYCLES:-$HOME/dev/pycles}/Csrc" check.mm -o "$out/check"
cd "$out"
./check
