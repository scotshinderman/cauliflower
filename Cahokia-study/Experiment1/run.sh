set -eu
cd "$(dirname "$0")"
sh build.sh
out="$HOME/Downloads/Cahokia-study/Experiment1"
mkdir -p "$out"
mkdir -p "$out/frames"
STRIDE=1 /var/tmp/cahokia-legacy/Experiment1/study "$HOME/Downloads/wdas_cloud/wdas_cloud_half.vdb" assembly.txt .48 "$out/frames" .5
sh encode.sh
