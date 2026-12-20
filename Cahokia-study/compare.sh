set -eu
cd "$HOME/Downloads/Cahokia-study"
# Keep the same sky framing as the region of the photo being compared.
ffmpeg -v error -y -i Cahokia_1.jpg -i render.png -filter_complex '[0:v]format=rgb24,crop=768:480:216:0,pad=778:480:0:0:color=0x121722[a];[1:v]scale=768:480:flags=lanczos,format=rgb24[b];[a][b]hstack' -frames:v 1 comparison.png
