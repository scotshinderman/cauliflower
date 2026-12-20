set -eu
cd "$(dirname "$0")"
mkdir -p /var/tmp/cahokia-legacy/Experiment1
clang++ -O3 -std=c++20 -I/opt/homebrew/include -L/opt/homebrew/lib -lopenvdb -ltbb -framework Foundation -framework Metal -fobjc-arc -DRENDER_SHADER='"study.metal"' study.cpp Renderer.mm -o /var/tmp/cahokia-legacy/Experiment1/study
