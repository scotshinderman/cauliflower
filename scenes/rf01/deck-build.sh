#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
clang++ -I"${RF_SRC:-$here/../../src}" -std=c++17 -O3 -fobjc-arc -framework Metal -framework Cocoa "$here/deck.mm" "$here/DeckRenderer.mm" -o "$1/deck"
cp "$here/deck.metal" "$1/"
