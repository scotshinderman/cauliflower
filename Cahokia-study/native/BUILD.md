# Cahokia builds

Keep the app, CLI sources, Metal shaders, recipes and build configuration under ~/dev/cauliflower/Cahokia-study. The active project is native. The parent and Experiment1 contain the historical assembly scripts. All three share the output root ~/Downloads/Cahokia-study. Use /var/tmp for builds. The HIP and Disney VDB remain external inputs in Downloads.

## App and command-line tools

On macOS with Xcode, Homebrew OpenVDB and CMake, run

```sh
cd ~/dev/cauliflower
b=/var/tmp/cahokia-native
cmake -S . -B "$b" -DCAHOKIA=ON -DCMAKE_BUILD_TYPE=Release
cmake --build "$b" -j4 --target Cahokia cahokia_render cahokia_tests shape_run mountain_run billowy_run billowy_preview billowy_sites billowy_first billowy_octave
bin="$b/Cahokia-study/native"
"$bin/cahokia_tests"
open "$bin/Cahokia.app"
```

cahokia_render renders the Disney assembly. billowy_preview renders fog grids and saves PNGs beside the input VDBs. shape_run, mountain_run and billowy_run process nodes without a UI. For just the five Billowy tools from the same sources, configure separately and pass --bin-dir /var/tmp/cahokia-billowy to billowy.py.

```sh
cmake -S ~/dev/cauliflower/Cahokia-study/native/standalone -B /var/tmp/cahokia-billowy -DCMAKE_BUILD_TYPE=Release
cmake --build /var/tmp/cahokia-billowy -j4
```

## Reproduce the first iteration

Use the captured probes already in Downloads, or uncomment the two capture commands together to regenerate them with Houdini. The input is frame 1 of basic_billowy_cloud.hip after the first density profile. Captures and results are replaced in the specified folder.

```sh
cd ~/dev/cauliflower/Cahokia-study/native
bin=/var/tmp/cahokia-native/Cahokia-study/native
d="$HOME/Downloads/Cahokia-study/Billowy/first-pass"
mkdir -p "$d"
# "$bin/billowy_sites" "$d/../reference/cloudadjustdensityprofile1.vdb" "$d/sites.bin"
# /Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources/bin/hython capture_first.py "$d"
"$bin/billowy_first" "$d"
python3 analyze_first.py "$d"
"$bin/billowy_preview" "$d/houdini.vdb" "$d/native.vdb"
ffmpeg -v error -y -i "$d/houdini.vdb.png" -i "$d/native.vdb.png" -filter_complex hstack -frames:v 1 "$d/comparison.png"
```

## One unwarped octave

The active cloudbillowynoise2 branch uses noisetype 2, the four-dimensional scalar VEX xnoised function with four derivatives. The probe holds the noise coordinates identical, bypassing the flow, distortion, additional octaves, gain and density sampling. It uses the first pass closest points divided by 1.82801 at w = 0 and 10, plus two deterministic sets of arbitrary 4D coordinates. Each binary row has nine float32 values in the order x, y, z, w, raw value and four partials.

```sh
cd ~/dev/cauliflower/Cahokia-study/native
bin=/var/tmp/cahokia-native/Cahokia-study/native
study="$HOME/Downloads/Cahokia-study"
a="$study/Billowy/octave"
basis="$study/Mountain/reference/basis.bin"
# Optional recapture using the first-pass surfaceP.bin
# /Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources/bin/hython capture_octave.py "$a"
"$bin/billowy_octave" "$basis" "$a" > "$a/metrics.json"
```

XNoise4.hpp implements the stretched 4D OpenSimplex lattice. It scales input by 1.25, XORs four axis permutations, and uses four consecutive components of the first gradient channel. For each contributing vertex the weight is max(0, 2 − squared distance) raised to the fourth power. The sum of weighted gradient dot products is divided by 12 and shifted by 0.5. The derivative includes the input scale. The Billowy node subsequently maps raw values to 2v − 0.5 without scaling the derivative.

The table is a one-time local HDK export shared with Mountain. Changing positions or scales needs no new capture. To use the new basis in billowy_run or billowy_first, prefix the command with `CAHOKIA_XNOISE_BASIS="$basis"`. Omitting this variable keeps the old hash basis for reproducibility. The new switch leaves the approximate flow and all later stages unchanged.
