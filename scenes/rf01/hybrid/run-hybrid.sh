#!/bin/sh
# Use a new output directory per experiment to avoid reusing older images.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=${1:-/var/tmp/cloudsim-$(id -u)/hybrid}
mkdir -p "$root"
root=$(cd "$root" && pwd)
if [ -e "$root/A/0.lwc" ]; then echo "Choose an empty output directory." >&2; exit 1;fi
bin="$root/tools"
sh "$here/hybrid-build.sh" "$bin"
sh "$here/../deck-build.sh" "$bin"
sh "$here/compare-build.sh" "$bin"
cd "$bin"
for mode in A B C; do
    ./hybrid "$mode" 180 "$root" > "$root/$mode.log"
done
cmp "$root/A/0.lwc" "$root/B/0.lwc"
cmp "$root/B/0.lwc" "$root/C/0.lwc"
./crests "$root" > "$root/crests.csv"
python3 "$here/verify-hybrid.py" "$root"
sh "$here/sequence.sh" "$bin" "$root"
for view in wide oblique; do ./compare "$root" "$view";done
