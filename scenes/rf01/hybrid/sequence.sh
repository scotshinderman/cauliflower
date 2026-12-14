#!/bin/sh
set -eu
cd "$1"
root="$2"
export RF_FINITE=680 RF_FILTER=1
for m in A B C passive; do mkdir -p "$root/$m/wide" "$root/$m/oblique"; done
for angle in ${VIEWS:-wide oblique}; do
    tilt=0; size=640; samples=128;span=2480;export RF_FINITE=750
    if [ "$angle" = oblique ];then export RF_FINITE=680;tilt=36;size=512;samples=96;span=2550;fi
    for i in $(seq 0 36);do
        t=$((i*5))
        for m in A B C passive; do
            p="$root/$m/$t.lwc"
            dst="$root/$m/$angle/$i.png"
            [ -f "$dst" ] && continue
            tries=0
            while [ ! -f "$p" ] || [ "$(stat -f %z "$p")" != 44236800 ]; do
                sleep 3;tries=$((tries+1));[ $tries -lt 240 ] || exit 2
            done
            ./deck "$p" "$dst" $size $samples $tilt 64 $span
            echo "$angle $i $m"
        done
    done
done
