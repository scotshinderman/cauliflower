set -eu
cd "$(dirname "$0")"
sh build.sh
out="$HOME/Downloads/Cahokia-study"
mkdir -p "$out"
/var/tmp/cahokia-legacy/study "$HOME/Downloads/wdas_cloud/wdas_cloud_half.vdb" assembly.txt .48 "$out/render.pfm"
ffmpeg -v error -y -i "$out/render.pfm.ppm" "$out/render.png"
sh compare.sh
