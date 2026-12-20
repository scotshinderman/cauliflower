set -eu
cd "$(dirname "$0")"
sh build.sh
out="$HOME/Downloads/Cahokia-study"
mkdir -p "$out"
/var/tmp/cahokia-legacy/study "$HOME/Downloads/wdas_cloud/wdas_cloud_half.vdb" assembly.txt .48 "$out/custom.pfm" "${1:-1}"
ffmpeg -v error -y -i "$out/custom.pfm.ppm" "$out/custom.png"
