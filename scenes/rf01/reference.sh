#!/bin/sh
# Extract the plotted square from the supplied 1354×1024 screen recording.
# Both axes span 3360 m. Restore equal x and y scale before comparing.
set -eu
mkdir -p "$2"
ffmpeg -v error -y -ss 6 -i "$1" -an -vf 'fps=15,format=rgb24,crop=840:688:202:109,scale=504:504:flags=lanczos,setsar=1' -frames:v 101 -start_number 0 "$2/%04d.png"
