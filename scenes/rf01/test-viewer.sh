#!/bin/sh
# Pass the full inversion build directory (including the bundled movies).
# Smoke tests use the live panel and worker without interactive input.
set -eu
cd "$1"
app=RF01.app/Contents/MacOS/RF01
run=$(mktemp -d /tmp/rf01-verify.XXXXXX)
./solve192 30 "$run/first.bin"
RF01_TEST=1 RF01_COMPLETE=1 RF01_COARSE=1 RF01_CUSTOM=1 "$app"
RF01_DECK=1 RF01_REFERENCE=1 RF01_PAIR=1 RF01_TEST=1 RF01_CHECK_FRAME="$run/first.bin" "$app"
