set -eu
cd "$HOME/Downloads/Cahokia-study/Experiment1"
ffmpeg -v error -y -framerate 24 -i frames/%04d.ppm -frames:v 145 -vf 'scale=out_color_matrix=bt709,format=yuv420p' -colorspace bt709 -color_primaries bt709 -color_trc bt709 -c:v libx264 -crf 14 -preset medium -movflags +faststart crown.mp4
ffmpeg -v error -y -i frames/0000.ppm -i frames/0144.ppm -filter_complex 'hstack,scale=1536:600' -frames:v 1 endpoints.png
