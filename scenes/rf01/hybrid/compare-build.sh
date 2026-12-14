#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
clang++ -O3 -std=c++17 "$here/crests.cpp" -o "$1/crests"
clang++ -I"$here/.." -fobjc-arc -O3 -std=c++17 -framework AVFoundation -framework Cocoa -framework CoreVideo -framework CoreMedia "$here/compare.mm" -o "$1/compare"
