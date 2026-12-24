#!/bin/sh
# Pass the RF01 executable, the volume folder and an output folder.
set -eu
rf01=$1
vol=$2
out=$3
mkdir -p "$out/frames"
"$rf01" render "$vol/2700.lwc" "$out/deck45.png" 1440 4096 39 64 2650 filter=1
for i in $(seq 80 180); do
    path="$vol/$((i*30)).lwc"
    start=$(date +%s)
    while [ ! -f "$path" ]; do
        [ $(($(date +%s)-start)) -lt 900 ] || exit 2
        sleep 5
    done
    echo "frame $i"
    "$rf01" render "$path" "$out/frames/$i.png" 896 512 39 64 2650 filter=1
done
ffmpeg -v error -y -framerate 8 -start_number 80 -i "$out/frames/%d.png" -frames:v 101 -c:v libx264 -crf 14 -pix_fmt yuv420p -movflags +faststart "$out/deck.mp4"
