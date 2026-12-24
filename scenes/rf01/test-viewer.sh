#!/bin/sh
# Pass the RF01 executable, then the arguments of "RF01 view" for the inversion
# comparison: both recordings, reference= and deck=.
# Smoke tests use the live panel and worker without interactive input.
set -eu
rf01=$1
shift
run=$(mktemp -d /tmp/rf01-verify.XXXXXX)
"$rf01" solve 30 "$run/first.bin" cells=192
RF01_TEST=1 RF01_COMPLETE=1 RF01_COARSE=1 RF01_CUSTOM=1 "$rf01" view "$@"
RF01_DECK=1 RF01_REFERENCE=1 RF01_PAIR=1 RF01_TEST=1 RF01_CHECK_FRAME="$run/first.bin" "$rf01" view "$@"
