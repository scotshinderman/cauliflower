# Cahokia builds

Keep the app, CLI sources, Metal shaders, recipes and build configuration under ~/dev/cauliflower/Cahokia-study. The active project is native. The parent and Experiment1 contain the historical assembly scripts. All three share the output root ~/Downloads/Cahokia-study. Use /var/tmp for builds. The HIP and Disney VDB remain external inputs in Downloads.

## Recover a deleted Downloads folder

Run from any directory with Xcode tools, CMake and Homebrew OpenVDB. Only inventory and full mode need `~/Downloads/basic_billowy_cloud.hip`. Full mode also needs a licensed Houdini installation and ffmpeg. The Disney pane reads the separately downloaded `~/Downloads/wdas_cloud/wdas_cloud_half.vdb`.

```sh
sh ~/dev/cauliflower/Cahokia-study/restore.sh --viewer
open -n /var/tmp/cahokia-recovery/Cahokia-study/native/Cahokia.app
```

* **--inventory** uses Python alone. It runs `Cahokia-study/hip_inventory.py` to produce the text inventory in Downloads, then `Cahokia-study/native/build_network.py` to generate a temporary JSON copy. It compares the result against the tracked `native/Billowy.json`. The inventory contains wiring and parameters only.
* **--viewer** builds and tests the Release app. First launch generates the native cloud in an empty study folder. No HIP, captured tables or VDBs are needed.
* **--full** also recooks the Houdini stages, exports flow coefficients, builds the calibrated native and seed 42 versions, and regenerates the three comparison reports. Allow several GB and substantially more time than viewer mode. Run `sh ~/dev/cauliflower/Cahokia-study/restore.sh --full` instead of the viewer command. Close the viewer before refreshing its data. Historical assembly movies, arbitrary seeds and optional noise diagnostics are outside this recovery.

The script writes to `~/Downloads/Cahokia-study`. It keeps existing seed folders. Reopen the app on completion. The manual build steps below assume a separate single-configuration build directory. If that directory already contains an Xcode project, keep using the recovery command or use a fresh build directory.

## Open the viewer with existing outputs

The app bundles seed_noise, shape_run, mountain_run, billowy_run and billowy_hero. To compare against the previous seeded cloud after full recovery, or generate a fresh seed headlessly, use

```sh
bin=/var/tmp/cahokia-recovery/Cahokia-study/native
open -n "$bin/Cahokia.app" --args --compare-previous
cd ~/dev/cauliflower/Cahokia-study/native
python3 -B seeded_chain.py --native 43 --bin-dir "$bin"
```

Choose an unused seed for the CLI. To test the bundled helpers independently, set `CAHOKIA_NATIVE_TEST=1` and `CAHOKIA_NETWORK_TEST` to an empty directory when running the app executable. It generates seed 42 there and saves front.png.

On macOS with Xcode, Homebrew OpenVDB and CMake, run

```sh
cd ~/dev/cauliflower
b=/var/tmp/cahokia-native
cmake -S . -B "$b" -DCAHOKIA=ON -DCMAKE_BUILD_TYPE=Release
cmake --build "$b" -j4 --target Cahokia cahokia_render cahokia_tests shape_run shape_probe mountain_run billowy_hero hero_measure billowy_run billowy_preview billowy_sites billowy_first billowy_octave billowy_warp billowy_flow
bin="$b/Cahokia-study/native"
"$bin/cahokia_tests"
open "$bin/Cahokia.app"
```

cahokia_render renders the Disney assembly. billowy_preview renders fog grids and saves PNGs beside the input VDBs. shape_run, mountain_run and billowy_run process nodes without a UI. The standalone build excludes the viewer and hero stages. For just the seven Billowy tools from the same sources, configure separately and pass --bin-dir /var/tmp/cahokia-billowy to billowy.py.

```sh
cmake -S ~/dev/cauliflower/Cahokia-study/native/standalone -B /var/tmp/cahokia-billowy -DCMAKE_BUILD_TYPE=Release
cmake --build /var/tmp/cahokia-billowy -j4
```

## Prepare missing data

Skip this section if the captures, basis tables and point replay are already installed. These commands refresh files under Downloads. They require the local Houdini SDK, hython, a license and ~/Downloads/basic_billowy_cloud.hip. Use the full project build above.

```sh
cd ~/dev/cauliflower/Cahokia-study/native
H=/Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources
study="$HOME/Downloads/Cahokia-study"
root="$study/Billowy"
mkdir -p "$root/flow"
sh setup_mountain.sh
clang++ -O3 -DSIZEOF_VOID_P=8 -std=c++20 -I"$H/toolkit/include" -L"$H/../Libraries" \
    -Wl,-rpath,"$H/../Libraries" -lHoudiniUT export_flow.cpp -o /var/tmp/cahokia-native/export_flow
/var/tmp/cahokia-native/export_flow "$root/flow/basis.bin"
"$H/bin/hython" capture.py "$study/Basic"
python3 -B shape_replay.py --refresh --vdb
"$H/bin/hython" capture_billowy.py "$root/reference"
"$H/bin/hython" capture_hero.py "$root/hero"
```

To repeat the particle replay from existing samples use `python3 -B shape_replay.py --vdb`. For independent particles see [Shape.md](Shape.md). The first density profile always starts with the captured cloudclip5 grid.

## Corrected four-stage comparison

With the calibration files and frame-one captures installed, run

```sh
cd ~/dev/cauliflower
cmake --build /var/tmp/cahokia-native --target billowy_run billowy_preview -j4
python3 -B Cahokia-study/native/compare_chain.py
```

Open `~/Downloads/Cahokia-study/Billowy/corrected-chain/comparison.html`. The script sets both basis paths for its child processes, generates the full chain starting at cloudclip5.vdb and renders each side with the same camera and lighting. It replaces only the outputs for this comparison. Add `--report-only` to rebuild the report and crops from the existing images and measurements. Requires ffmpeg for paired images.

The flow and simplex tables are used in the four coarse iterations. The fine preset uses the same warped simplex with different parameters, approximate cellular erosion and no flow. The input to the second density profile is the resulting native VDB. No Houdini grid is inserted between native stages. The output ends before the wispy branch.

## Basic Billowy through HERO_CLOUD

Run the corrected four-stage comparison first. The native preset reads its
profile3.vdb, Mountain/reference and Billowy/flow/basis.bin. The optional
reference cook uses the original downloaded HIP and Houdini's profile 3.
It changes the loaded network in memory only. Run from Cahokia-study/native.

```sh
cd ~/dev/cauliflower/Cahokia-study/native
build=/var/tmp/cahokia-native
bin="$build/Cahokia-study/native"
root="$HOME/Downloads/Cahokia-study/Billowy"
a="$root/hero"
cmake --build "$build" --target billowy_hero hero_measure billowy_preview Cahokia -j3
(
set -e
for stage in clips wisps finish; do
    "$bin/billowy_hero" "$stage" "$root" "$a/chain"
done
"$bin/hero_measure" "$a" >"$a/metrics.csv"
for k in cloudclip1 cloudclip2 body volumenoisefog1 cloudwispynoise1 volumewrangle2 vdbcombine4 HERO_CLOUD; do
    "$bin/billowy_preview" --hero "$a/reference/$k.vdb" "$a/chain/$k.vdb"
done
python3 hero_report.py "$a"
)
open -n "$bin/Cahokia.app"
```

To test the camera, create an output directory and set CAHOKIA_HERO_TEST
to its absolute path when running the executable inside Contents/MacOS.
Compare front.png and reset.png with chain/HERO_CLOUD.vdb.png using cmp.

## Seeded table comparison

Use the full project build. Keep the existing corrected profile1.vdb, current HERO_CLOUD VDB and PNG, and the Houdini HERO_CLOUD VDB. No Houdini installation is required for this run. Choose an unused unsigned 32-bit seed for a new run. The generator refuses existing output directories.

```sh
cd ~/dev/cauliflower/Cahokia-study/native
cmake --build /var/tmp/cahokia-native --target seed_noise billowy_run billowy_hero billowy_preview hero_measure -j4
python3 -B seeded_chain.py 44
```

The first comparison uses seed 42. Run `python3 -B seeded_chain.py 42 --report-only` to regenerate the pairs and measurements from its existing volumes and images. Open `~/Downloads/Cahokia-study/Billowy/seeded/42/comparison.html`. The first report pair uses the seeded output on the left and the Houdini capture on the right. The subsequent pairs compare native calibrated and seeded tables. This report applies only to earlier shared-profile runs. The report tool renders its PNG if needed.

To generate just the two binary bases and Mountain curves, run `/var/tmp/cahokia-native/Cahokia-study/native/seed_noise 42 "$HOME/Downloads/Cahokia-study/example-42"`. The output directory mirrors the Mountain/reference and Billowy/flow layout. Table generation uses only C++ and has no HDK dependency.

## Graph regression check

Run after both comparisons and the particle replay. This test also loads the Disney half-resolution VDB. It exercises all 28 selections, both layouts, the inspector, clip outputs and camera controls.

```sh
(
set -e
bin=/var/tmp/cahokia-native/Cahokia-study/native
a="$HOME/Downloads/Cahokia-study/Billowy/hero"
out=$(mktemp -d "$a/graph-check.XXXXXX")
CAHOKIA_NETWORK_TEST="$out" "$bin/Cahokia.app/Contents/MacOS/Cahokia"
cmp "$out/front.png" "$a/../native/42/Billowy/hero/chain/HERO_CLOUD.vdb.png"
cmp "$out/front.png" "$out/reset.png"
cmp "$out/moved.png" "$out/returned.png"
)
```

To test generation, also set `CAHOKIA_GENERATE_TEST=43` for the same offscreen command. The test opens seed 42, generates or retrieves 43, selects the calibrated result and reloads the cached seed. Compare generated.png with cached.png and calibrated.png with the original calibrated Metal preview.

## Verify the paired viewer

After full recovery, run the following from any directory. The app uses the same linked camera as the interactive viewer and writes the left and right images separately. Both front views must match the corresponding headless images. Orbit, pan and zoom must move both views, and Reset must restore them exactly.

```sh
(
set -e
app=/var/tmp/cahokia-recovery/Cahokia-study/native/Cahokia.app
root="$HOME/Downloads/Cahokia-study/Billowy"
out=$(mktemp -d "$root/paired-check.XXXXXX")
CAHOKIA_NETWORK_TEST="$out" "$app/Contents/MacOS/Cahokia" --compare-houdini
cmp "$out/front-native.png" "$root/native/42/Billowy/hero/chain/HERO_CLOUD.vdb.png"
cmp "$out/front-houdini.png" "$root/hero/reference/HERO_CLOUD.vdb.png"
for side in native houdini; do
    cmp "$out/front-$side.png" "$out/reset-$side.png"
    if cmp -s "$out/front-$side.png" "$out/orbit-$side.png"; then exit 1; fi
done
echo "$out/front-viewer.png"
)
```

## Optional noise diagnostics

The following probes isolate individual operations. They are independent of the viewer. For direct invocations of billowy_run or billowy_first, select both calibrated functions in the same shell. compare_chain.py already sets these variables for its child processes.

```sh
study="$HOME/Downloads/Cahokia-study"
export CAHOKIA_XNOISE_BASIS="$study/Mountain/reference/basis.bin"
export CAHOKIA_FLOW_BASIS="$study/Billowy/flow/basis.bin"
```

Omitting a variable selects the corresponding approximate fallback. The hero tool reads calibration files directly from the study directories.

### Reproduce the first iteration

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

### One unwarped octave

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

The table is a one-time local HDK export shared with Mountain. Changing positions or scales needs no new capture.

### Eight octaves without flow

```sh
cd ~/dev/cauliflower/Cahokia-study/native
bin=/var/tmp/cahokia-native/Cahokia-study/native
study="$HOME/Downloads/Cahokia-study"
a="$study/Billowy/warp"
# Optional refresh from the original HIP and first-pass/surfaceP.bin
# /Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources/bin/hython capture_warp.py "$a"
"$bin/billowy_warp" "$study/Mountain/reference/basis.bin" "$a" > "$a/metrics.csv"
```

The fixed test covers the coarse first pass of cloudbillowynoise2. The helper reads the actual VOP function from Houdini in a temporary directory. It bypasses flow, runs a point wrangle for each layer and prefix, and checks that tracing gives the same float32 averages as the unmodified VEX function. With unit stretch the prefix length does not affect the earlier coordinates. Each binary holds arrays of float32 coordinates, gradients, outgoing warps (four components each), raw noise and running average in that order.

Warp.hpp implements the calibrated fractal for both presets. The comparator starts directly at the closest points, before gain, gamma and layer combination. In metrics.csv, old_avg uses the new XNoise4 basis with the earlier coordinate rules. w_only_avg corrects just the fourth coordinate. avg also follows VEX frequency and distortion operation order. replay_raw and replay_gradient sample native XNoise4 at VEX positions without feeding back native errors. All error columns are RMS unless marked absolute. Vector RMS is per component.

### Zero-phase flow advection

Use the existing local tables and probes to compare the six-octave preset, its filter contribution and the downstream signed amount at matching closest points.

```sh
cd ~/dev/cauliflower/Cahokia-study/native
bin=/var/tmp/cahokia-native/Cahokia-study/native
study="$HOME/Downloads/Cahokia-study"
a="$study/Billowy/flow"
# Optional recapture using first-pass/surfaceP.bin
# /Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources/bin/hython capture_flow.py "$a"
"$bin/billowy_flow" "$a" "$study/Mountain/reference/basis.bin" > "$a/metrics.csv"
```

The surface and validation input files use float32 XYZ arrays. The first array contains positions. Each of seven groups contains the individual term, unfiltered running displacement and actual VOP output at that octave setting. Native vector files store seven pairs of XYZ vectors per point in term, running total order.

## Disney transport comparison

These commands use the repository root, a separate Xcode build and a Python environment with Mitsuba 3.9.1, NumPy and Pillow. Use the half-resolution Disney VDB and the supplied Mitsuba EXR in ~/Downloads/wdas_cloud. The exported float volume uses about 919 MiB.

```sh
cd ~/dev/cauliflower
b=/var/tmp/cahokia-disney-xcode
cmake -S . -B "$b" -DCAHOKIA=ON -G Xcode
cmake --build "$b" --config Release --target Cahokia cahokia_tests disney_transport -j4
bin="$b/Cahokia-study/native/Release"
"$bin/cahokia_tests"
cd Cahokia-study/native
out="$HOME/Downloads/Cahokia-study/Disney-transport"
mkdir -p "$out/cpu"
"$bin/disney_transport" "$HOME/Downloads/wdas_cloud/wdas_cloud_half.vdb" "$out"
"$bin/disney_transport" --studio "$out"
uv venv --python 3.12 /var/tmp/cahokia-mi-env
py=/var/tmp/cahokia-mi-env/bin/python
uv pip install --python "$py" mitsuba==3.9.1 numpy pillow
ln -sf ../density.vol "$out/cpu/density.vol"
"$py" disney_transport.py "$out" 200 8 4 2
RR_DEPTH=64 FIRST_SEED=321 "$py" disney_transport.py "$out/cpu" 200 96 8 -1 > "$out/cpu/log"
"$py" disney_report.py "$out" > "$out/metrics.txt"
```

The positional render arguments are output folder, image width, samples per pixel, batch size and path depth. Depth 2 isolates single scattering and −1 allows unrestricted depth with Russian roulette. The last command compares unexposed, linear Rec. 709 luminance. Both engines sample the same 800 × 500 × 602 float grid with the viewer’s orthographic projection, unit albedo, HG g = 0.877, extinction scale 1.62 and directional sunlight. The Metal image is integrated over 4 × 4 pixel blocks to match the 200 × 125 Mitsuba film. The sun-only images isolate transport. The matched pair adds the same Metal sky fill, transmittance, backdrop, haze and exposure to both. The overview applies the same Gaussian filter to both linear images. Finite Monte Carlo sampling leaves rare bright outliers. All metrics use unfiltered samples.

The separate studio.png pair uses the WDAS perspective camera, RGB sun, sky and extinction scale 4, with both images displayed at unit exposure. Metal retains the viewer grid, scales its sky probes to the scene sky and omits the diffuse ground disk. Disney’s supplied Mitsuba EXR uses the original higher-resolution asset. This pair illustrates the combined differences. Use the same-grid pair for measuring the scattering approximation.

Cloud data and reference image © 2017 Disney Enterprises, Inc., [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). The comparisons use resampled density and new Metal and Mitsuba renders.
