#!/bin/sh
# Run inside the renderer build directory with volume path and output directory.
set -eu
vol=$1
out=$2
mkdir -p "$out/frames"
export RF_FILTER=1
./deck "$vol/2700.lwc" "$out/deck45.png" 1440 4096 39 64 2650
for i in $(seq 80 180); do
    path="$vol/$((i*30)).lwc"
    start=$(date +%s)
    while [ ! -f "$path" ]; do
        [ $(($(date +%s)-start)) -lt 900 ] || exit 2
        sleep 5
    done
    echo "frame $i"
    ./deck "$path" "$out/frames/$i.png" 896 512 39 64 2650
done
ffmpeg -v error -y -framerate 8 -start_number 80 -i "$out/frames/%d.png" -frames:v 101 -c:v libx264 -crf 14 -pix_fmt yuv420p -movflags +faststart "$out/deck.mp4"
