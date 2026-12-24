# Cahokia builds

Keep the app, CLI sources, Metal shaders, recipes and build configuration under ~/dev/cauliflower/Cahokia-study. The active project is native. The parent and Experiment1 contain the historical assembly scripts. All three share the output root ~/Downloads/Cahokia-study. Use /var/tmp for builds. The HIP and Disney VDB remain external inputs in Downloads.

## Native workflow

Start at the repository root. The native app and command-line tools require macOS with Metal, Xcode and the Metal compiler, Python 3, CMake 3.20+ and OpenVDB. Install missing command-line dependencies with `brew install cmake openvdb ffmpeg`. Only movie encoding and some optional reports need ffmpeg. The labeled movie comparison also needs Pillow.

```sh
cd ~/dev/cauliflower
b=/var/tmp/cahokia-xcode
cmake -S . -B "$b" -G Xcode -DCAHOKIA=ON
cmake --build "$b" --config Release --target cahokia_native -j4
ctest --test-dir "$b" -C Release -R '^cahokia_core_checks$' --output-on-failure
bin="$b/Cahokia-study/native/Release"
src="$PWD/Cahokia-study/native"
study="$HOME/Downloads/Cahokia-study"
open -n "$bin/Cahokia.app"
```

The `cahokia_native` target builds one `cahokia` static library and the Cahokia app. The app executable also provides every command-line operation; run `Cahokia.app/Contents/MacOS/Cahokia help` to list commands. The viewer and CLI link the same library, and the viewer launches its own executable for generation tasks. With Unix Makefiles use a separate build tree and omit `/Release` from `bin`.

### Generate an exact native input

Keep the variables above in the same shell. The animation uses shape lift 0.75 and Mountain roughness 0.9. Plain seed 999 uses 1 and 0.4 respectively. This command generates that edited cloud as run `999-shoulder`, reusing a completed run if present. The parameters are saved in its `settings.json`.

```sh
run=999-shoulder
hero="$study/Billowy/native/$run/Billowy/hero/chain/HERO_CLOUD.vdb"
if [ ! -s "$hero" ]; then
    python3 -B "$src/seeded_chain.py" --native 999 --shoulder --bin-dir "$bin"
fi
open -n "$bin/Cahokia.app" --args --saved-run "$run"
```

For a default cloud use `python3 -B "$src/seeded_chain.py" --native 43 --bin-dir "$bin"` with an unused seed. The CLI refuses an existing output directory. To rebuild independently of an existing cache, pass `--study "$study/verify/Billowy"`. The CLI writes the final path to stdout and stage details to `progress.log` in the run folder. The viewer reads the standard cache root.

### Sparse Metal preview

Build the top-level `cahokia_native` target for the shared library and app CLI.
Use a fresh study directory for each comparison. These commands recreate the edited seed 999 shot.

```sh
out="$HOME/Downloads/Cahokia-study/compare-$(date +%Y%m%d-%H%M%S)"
CAHOKIA_NODES=metal /usr/bin/time -l python3 -B "$src/seeded_chain.py" --native 999 --shoulder --timings --bin-dir "$bin" --study "$out"
/usr/bin/time -l python3 -B "$src/seeded_chain.py" --native 999 --shoulder --timings --sparse --bin-dir "$bin" --study "$out"
ffmpeg -v error -i "$out"/native/*/Billowy/hero/chain/HERO_CLOUD.vdb.png -i "$out"/sparse/*/Billowy/hero/chain/HERO_CLOUD.png -filter_complex hstack -frames:v 1 "$out/pair.png"
grep 'peak memory footprint' "$out"/*/*/progress.log
```

The last outer `real` measurement includes the full chain and both PNGs. For sparse generation add
`setup_s` to the worker's `regenerate_s` (excludes process startup). Use the largest worker footprint in each
progress log. Python's own footprint misses private GPU allocations. The two workflows have different
outputs on disk. The reference CLI stores VDB stages. Sparse mode saves the seeded tables, points, log, preview and slice.

[The Metal driver](Sparse.mm) consumes the Mountain points and seeded tables.
[Sparse.metal](Sparse.metal) builds a fixed page map over 1024 × 640 × 768 possible voxels and
compacts 8³ blocks around particles with extra space for displacement and lower fog transport.
The host reads two block counts to size private buffers. Density, gradients, history, transport and
filtering stay on Metal until the shared preview integrator returns RGBA pixels. A 9³ atlas tile
adds the neighboring faces, edges and corner needed for trilinear interpolation of each 8³ block.

The CLI uses a fixed camera. The top-level graph viewer defaults to sparse rendering with
orbit, pan, zoom, slice and path tracing. Launch it with the saved seed 999 preset using

```sh
"$bin/Cahokia.app/Contents/MacOS/Cahokia" --saved-run 999-shoulder
```

The viewer reuses saved points from the native cache or stores new inputs under
`Billowy/sparse/<run>`. Both preview and path tracing bind the selected stage's
same Metal atlas. The tracer bounds the density in each block, plus one voxel for
trilinear support, on the GPU. Flights stop at block faces. In clear air they
skip most of the way to the nearest occupied block. To run the
graph smoke test, set `CAHOKIA_NETWORK_TEST` to a fresh output folder and
`CAHOKIA_NATIVE_TEST=1 CAHOKIA_SPARSE_TEST=1` and run the executable without arguments.
It also cancels one animation and saves a short one as `movie.mp4`. CTest runs the same check as `cahokia_graph_ui`. It needs a logged-in session but no reference files.
The test exits with 0, or prints the failed check and exits with 1. The scenarios are in
[NetworkTest.mm](NetworkTest.mm).

The grid has a fixed Basic Billowy extent. GPU distance
reinitialization uses subvoxel crossings and iterative Eikonal updates, with half-precision wind
offsets and a finite halo. Expect small differences at density boundaries. Check the center slice
as well as the lit image before relying on a new preset.

### Metal node acceleration

The top-level build compiles [NodeCompute.metal](NodeCompute.metal) into the app's default Metal library and links node generation into the shared library. Set `CAHOKIA_NODES=metal` for GPU-assisted generation. Set `CAHOKIA_NODES=cpu` for OpenVDB/TBB. With no override, the graph viewer uses the sparse pipeline and CLI generation uses OpenVDB/TBB. These settings are independent of the renderer and path sampler.

```sh
CAHOKIA_NODES=metal "$bin/Cahokia.app/Contents/MacOS/Cahokia"
```

Choose a new seed or edited parameter set. The viewer cache key describes the recipe, so existing hits skip processing regardless of backend. For an isolated comparison use the variables above and fresh output directories.

```sh
cmake --build "$b" --config Release --target Cahokia
for backend in cpu metal; do
    CAHOKIA_NODES="$backend" python3 -B "$src/seeded_chain.py" --native 999 --shoulder \
        --bin-dir "$bin" --study "$study/compare-$backend"
done
"$bin/Cahokia.app/Contents/MacOS/Cahokia" hero-measure "$study/compare-cpu/native/$run/Billowy/hero/chain" \
    "$study/compare-metal/native/$run/Billowy/hero/chain" HERO_CLOUD
```

The GPU path needs the native flow and 4D basis tables generated by the chain. It dispatches active OpenVDB leaves in chunks and reads dense shared buffers over the current field bounds. OpenVDB still builds the signed distances, expands and prunes topology and writes the volumes. Wisps use three velocity components and two alternating scalar grids. These allocations can exceed device limits for large recipes. The CPU path remains the reference for numerical comparisons. Floating-point derivatives can diverge locally over eight warped octaves.

### Render a volume

```sh
"$bin/Cahokia.app/Contents/MacOS/Cahokia" billowy-preview --hero "$hero"
out="$study/studio-999"
mkdir -p "$out"
CAHOKIA_SAMPLING=classic "$bin/Cahokia.app/Contents/MacOS/Cahokia" disney-transport --hero "$out" "$hero" 64
open "$out/path.ppm"
```

The first command writes a shaded PNG and a slice PNG beside the VDB. The second renders the same native input using the Disney studio camera. It saves `studio` and `path` as linear PFM and display-encoded PPM pairs. The final argument is samples per pixel. Use a separate output directory per [sampling mode](renderer-notes.md#path-sampling). The studio and viewer cameras and environments differ. Compare sampling modes within one setup.

### Animate the shoulder

Run after the edited input step. Pick a fresh shot directory when changing interval counts. For a quick smoke test replace 96 with 2 in both invocations.

```sh
shot="$HOME/Downloads/Shoulder-999"
"$bin/Cahokia.app/Contents/MacOS/Cahokia" shoulder "$hero" "$shot/frames" 96
"$bin/Cahokia.app/Contents/MacOS/Cahokia" shoulder "$hero" "$shot/buds" 96 --buds
python3 -m venv "$b/movie-env"
"$b/movie-env/bin/python" -m pip install 'Pillow>=9.1'
"$b/movie-env/bin/python" "$src/shoulder_compare.py" "$shot"
open "$shot/shoulder-pair.mp4" "$shot/rim-pair.mp4"
```

The two sets of 97 PPM frames use about 460 MiB together. The renderer checks the initial linear image against the static preview. The comparison script checks the frame numbering and matching first images. It writes a 24 fps overview, a slower 16 fps crop and final-frame PNGs. Both use the same front camera, lighting and 75% filmic highlight setting. See [animation details](renderer-notes.md#seed-999-shoulder-study).

## Optional references and historical workflows

The sections below cover the HIP inventory, reference recooks, noise probes, studio comparisons and the paused atmospheric experiments. None is required for native generation or animation.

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

The app executable dispatches `seed-noise`, `shape-generate`, `mountain`, `billowy`, and `hero` subcommands from the shared library. To compare against the previous seeded cloud after full recovery, or generate a fresh seed headlessly, use

```sh
bin=/var/tmp/cahokia-recovery/Cahokia-study/native
open -n "$bin/Cahokia.app" --args --compare-previous
cd ~/dev/cauliflower/Cahokia-study/native
python3 -B seeded_chain.py --native 43 --bin-dir "$bin"
```

Choose an unused seed for the CLI. To test the native generation pipeline from the viewer, set `CAHOKIA_NATIVE_TEST=1` and `CAHOKIA_NETWORK_TEST` to an empty directory when running the app executable. It generates seed 42 there and saves front.png.

On macOS with Xcode, Homebrew OpenVDB and CMake, run

```sh
cd ~/dev/cauliflower
b=/var/tmp/cahokia-native
cmake -S . -B "$b" -DCAHOKIA=ON -DCMAKE_BUILD_TYPE=Release
cmake --build "$b" -j4 --target Cahokia
bin="$b/Cahokia-study/native"
"$bin/Cahokia.app/Contents/MacOS/Cahokia" test
open "$bin/Cahokia.app"
```

The `assembly-render`, `billowy-preview`, `shape-generate`, `mountain`, and `billowy` commands run without opening the viewer. Pass the build output directory to Python drivers with `--bin-dir`; they invoke the app executable's command parser.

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
cmake --build /var/tmp/cahokia-native --target Cahokia -j4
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
cmake --build "$build" --target Cahokia -j3
(
set -e
cli="$bin/Cahokia.app/Contents/MacOS/Cahokia"
for stage in clips wisps finish; do
    "$cli" hero "$stage" "$root" "$a/chain"
done
"$cli" hero-measure "$a" >"$a/metrics.csv"
for k in cloudclip1 cloudclip2 body volumenoisefog1 cloudwispynoise1 volumewrangle2 vdbcombine4 HERO_CLOUD; do
    "$cli" billowy-preview --hero "$a/reference/$k.vdb" "$a/chain/$k.vdb"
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
cmake --build /var/tmp/cahokia-native --target Cahokia -j4
python3 -B seeded_chain.py 44
```

The first comparison uses seed 42. Run `python3 -B seeded_chain.py 42 --report-only` to regenerate the pairs and measurements from its existing volumes and images. Open `~/Downloads/Cahokia-study/Billowy/seeded/42/comparison.html`. The first report pair uses the seeded output on the left and the Houdini capture on the right. The subsequent pairs compare native calibrated and seeded tables. This report applies only to earlier shared-profile runs. The report tool renders its PNG if needed.

To generate just the two binary bases and Mountain curves, run `/var/tmp/cahokia-native/Cahokia-study/native/Cahokia.app/Contents/MacOS/Cahokia seed-noise 42 "$HOME/Downloads/Cahokia-study/example-42"`. The output directory mirrors the Mountain/reference and Billowy/flow layout. Table generation uses only C++ and has no HDK dependency.

## Graph regression check

Run after both comparisons and the particle replay. This test also loads the Disney half-resolution VDB. It exercises all 28 selections, both layouts, the inspector, clip outputs and camera controls.

```sh
(
set -e
bin=/var/tmp/cahokia-native/Cahokia-study/native
cli="$bin/Cahokia.app/Contents/MacOS/Cahokia"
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

The following probes isolate individual operations. They use subcommands of the viewer's command-line interface. For direct invocations of `billowy` or `first-pass`, select both calibrated functions in the same shell. compare_chain.py already sets these variables for its child processes.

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
# "$cli" sites "$d/../reference/cloudadjustdensityprofile1.vdb" "$d/sites.bin"
# /Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources/bin/hython capture_first.py "$d"
"$cli" first-pass "$d"
python3 analyze_first.py "$d"
"$cli" billowy-preview "$d/houdini.vdb" "$d/native.vdb"
ffmpeg -v error -y -i "$d/houdini.vdb.png" -i "$d/native.vdb.png" -filter_complex hstack -frames:v 1 "$d/comparison.png"
```

### One unwarped octave

The active cloudbillowynoise2 branch uses noisetype 2, the four-dimensional scalar VEX xnoised function with four derivatives. The probe holds the noise coordinates identical, bypassing the flow, distortion, additional octaves, gain and density sampling. It uses the first pass closest points divided by 1.82801 at w = 0 and 10, plus two deterministic sets of arbitrary 4D coordinates. Each binary row has nine float32 values in the order x, y, z, w, raw value and four partials.

```sh
cd ~/dev/cauliflower/Cahokia-study/native
bin=/var/tmp/cahokia-native/Cahokia-study/native
cli="$bin/Cahokia.app/Contents/MacOS/Cahokia"
study="$HOME/Downloads/Cahokia-study"
a="$study/Billowy/octave"
basis="$study/Mountain/reference/basis.bin"
# Optional recapture using the first-pass surfaceP.bin
# /Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources/bin/hython capture_octave.py "$a"
"$cli" octave "$basis" "$a" > "$a/metrics.json"
```

XNoise4.hpp implements the stretched 4D OpenSimplex lattice. It scales input by 1.25, XORs four axis permutations, and uses four consecutive components of the first gradient channel. For each contributing vertex the weight is max(0, 2 − squared distance) raised to the fourth power. The sum of weighted gradient dot products is divided by 12 and shifted by 0.5. The derivative includes the input scale. The Billowy node subsequently maps raw values to 2v − 0.5 without scaling the derivative.

The table is a one-time local HDK export shared with Mountain. Changing positions or scales needs no new capture.

### Eight octaves without flow

```sh
cd ~/dev/cauliflower/Cahokia-study/native
bin=/var/tmp/cahokia-native/Cahokia-study/native
cli="$bin/Cahokia.app/Contents/MacOS/Cahokia"
study="$HOME/Downloads/Cahokia-study"
a="$study/Billowy/warp"
# Optional refresh from the original HIP and first-pass/surfaceP.bin
# /Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources/bin/hython capture_warp.py "$a"
"$cli" warp "$study/Mountain/reference/basis.bin" "$a" > "$a/metrics.csv"
```

The fixed test covers the coarse first pass of cloudbillowynoise2. The helper reads the actual VOP function from Houdini in a temporary directory. It bypasses flow, runs a point wrangle for each layer and prefix, and checks that tracing gives the same float32 averages as the unmodified VEX function. With unit stretch the prefix length does not affect the earlier coordinates. Each binary holds arrays of float32 coordinates, gradients, outgoing warps (four components each), raw noise and running average in that order.

Warp.hpp implements the calibrated fractal for both presets. The comparator starts directly at the closest points, before gain, gamma and layer combination. In metrics.csv, old_avg uses the new XNoise4 basis with the earlier coordinate rules. w_only_avg corrects just the fourth coordinate. avg also follows VEX frequency and distortion operation order. replay_raw and replay_gradient sample native XNoise4 at VEX positions without feeding back native errors. All error columns are RMS unless marked absolute. Vector RMS is per component.

### Zero-phase flow advection

Use the existing local tables and probes to compare the six-octave preset, its filter contribution and the downstream signed amount at matching closest points.

```sh
cd ~/dev/cauliflower/Cahokia-study/native
bin=/var/tmp/cahokia-native/Cahokia-study/native
cli="$bin/Cahokia.app/Contents/MacOS/Cahokia"
study="$HOME/Downloads/Cahokia-study"
a="$study/Billowy/flow"
# Optional recapture using first-pass/surfaceP.bin
# /Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources/bin/hython capture_flow.py "$a"
"$cli" flow "$a" "$study/Mountain/reference/basis.bin" > "$a/metrics.csv"
```

The surface and validation input files use float32 XYZ arrays. The first array contains positions. Each of seven groups contains the individual term, unfiltered running displacement and actual VOP output at that octave setting. Native vector files store seven pairs of XYZ vectors per point in term, running total order.

## Disney transport comparison

These commands use the repository root, a separate Xcode build and a Python environment with Mitsuba 3.9.1, NumPy and Pillow. Use the half-resolution Disney VDB and the supplied Mitsuba EXR in ~/Downloads/wdas_cloud. The exported float volume uses about 919 MiB.

```sh
cd ~/dev/cauliflower
b=/var/tmp/cahokia-disney-xcode
cmake -S . -B "$b" -DCAHOKIA=ON -G Xcode
cmake --build "$b" --config Release --target Cahokia -j4
bin="$b/Cahokia-study/native/Release"
cli="$bin/Cahokia.app/Contents/MacOS/Cahokia"
"$cli" test
cd Cahokia-study/native
out="$HOME/Downloads/Cahokia-study/Disney-transport"
mkdir -p "$out/cpu"
"$cli" disney-transport "$HOME/Downloads/wdas_cloud/wdas_cloud_half.vdb" "$out"
"$cli" disney-transport --studio "$out"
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

### Metal path tracing with the Disney studio camera

Use the same `bin`, `py` and `out` as above after exporting density.vol. The path tracer uses the 800 × 500 × 602 Disney preview volume, the studio transform and a 333 × 180 film. It is an offline option. The interactive viewer retains the original lighting.

```sh
"$cli" disney-transport --studio "$out"
"$cli" disney-transport --path "$out" 1024
"$cli" disney-transport --path-no-ground "$out" 512
"$py" disney_three.py "$out"
```

[Scatter.metal](Scatter.metal) tracks free flights with local bounds on extinction, samples new directions from the Henyey–Greenstein phase function and tests sun visibility at every collision. Rays continue across gaps until they escape. The host compacts unfinished paths in batches without a bounce cutoff. The default path pass includes the WDAS diffuse disk. The second pass omits it to match the old preview geometry. Both use the same camera, sun, unit scattering albedo, extinction, phase function and constant sky.

Use disney-three.png for the WDAS scene and disney-no-ground.png for the controlled comparison. The right pane always comes from the supplied full-resolution Disney Mitsuba EXR. All panes use unit exposure and the same sRGB display transform. The script reads linear PFM files because the legacy PPM writer applies viewer exposure. The metrics include the sky and measure mean absolute error in linear luminance.

### Native HERO_CLOUD in the same Disney camera

From the native directory, after the studio comparison above, run

```sh
hero="$HOME/Downloads/Cahokia-study/Billowy/native/42/Billowy/hero/chain/HERO_CLOUD.vdb"
mkdir -p "$out/native-42"
"$cli" disney-transport --hero "$out/native-42" "$hero" 1024
"$py" disney_three.py "$out/native-42" "$out"
open -n "$bin/Cahokia.app" --args --compare-trace
```

The command line fits the native grid to the same horizontal world span as the Disney preview. The reference pane reads the Disney Metal path.pfm. Both use the same studio camera and exposure. As in the Disney comparison, the preview omits the ground bounce. To compare multiple directories, pass the common parent and two or more label=folder arguments to disney_three.py.

The app uses its own interactive camera. To reopen a specific cached variant, append `--saved-run` followed by its folder name under Billowy/native. A plain seed such as `42` uses the standard settings. Edited versions are numbered `42-1`, `42-2` and so on. Each folder's `settings.json` records its seed, shape and Mountain parameters.

## Phase 3 — zero-time atmospheric conversion

The `hero-thermo` command uses the generated RF01 shader source. It only dispatches `thermo`. The 384² × 300 configuration here does not exercise the RF01 pressure solver or advance a timestep. The output is a scalar initialization, not a restart checkpoint.

```sh
cd ~/dev/cauliflower
b=/var/tmp/cahokia-disney-xcode
cmake -S . -B "$b" -DCAHOKIA=ON -G Xcode
cmake --build "$b" --config Release --target Cahokia -j3
bin="$b/Cahokia-study/native/Release"
cli="$bin/Cahokia.app/Contents/MacOS/Cahokia"
study="$HOME/Downloads/Cahokia-study"
hero="$study/Billowy/native/999-shoulder/Billowy/hero/chain/HERO_CLOUD.vdb"
run="$study/Phase3/seed-999"
mkdir -p "$run"
"$cli" hero-thermo "$hero" "$run"
"$cli" hero-thermo --wedge "$hero" "$run"
"$cli" hero-thermo --render "$run" reconstructed
"$cli" hero-thermo --render "$run" target
"$cli" disney-transport --hero "$run" "$hero" 1024
cd Cahokia-study/native
uv run --no-project --with numpy --with matplotlib --with pillow python hero_roundtrip.py "$run" "$run/path.pfm"
```

The comparison starts with the positive density inside the graph viewer’s HERO_CLOUD crop. Each group of 3³ native voxels fills one 4 m atmospheric cell. The last partial block uses zero padding. The native X, −Z, Y axes become the solver's X, Y, Z axes. The first block is at cell (48, 101, 45). Each positive density unit represents 1 g/m³ of liquid. This is a chosen water calibration for the artwork. The reconstructed render converts diagnosed liquid back to optical density and interpolates to the original camera grid. The target render repeats the interpolation on the input to isolate resampling loss.

Files contain little-endian float32, shaped (300,384,384) in Z,Y,X order, with pairs interleaved where applicable. `state.f32` contains theta_l minus 289 K and total water in g/kg minus 9. `levels.f32` contains 300 rows of center density, upper-face density, Exner function and pressure in Pa. `thermo.f32` contains buoyancy in m/s² after horizontal mean removal and liquid in kg/kg. `target.f32` stores liquid in g/m³. Verification checks all cells, including dry ones, and rejects invalid states or excess liquid and buoyancy errors.

Buoyancy is prescribed before mean removal as B times D/(D+0.25), where D is fog smoothed with two separable box filters. The baseline uses 68 m per pass and B = 0.02 m/s². The wedge varies each pass width (20 or 68 m) and B (0.01, 0.02 or 0.04 m/s²). Clear-air humidity uses the same 68 m smoothing in every case. The scalar inverse uses saturation inside the cloud and solves for temperature and total water at the desired virtual potential temperature. The wedge saves one vertical plane at y = 694 m per variant and full-volume statistics in wedge.csv. The clear positive fraction is the share of summed positive buoyancy in cells with zero target water. Negative surroundings arise from subtracting the horizontal mean and do not imply a downdraft.

### One-minute entrainment comparison

From the native directory, with the same build and HERO_CLOUD paths as above, run

```sh
minute="$run/minute"
mkdir -p "$minute"
cmake --build "$b" --config Release --target Cahokia
cli="$bin/Cahokia.app/Contents/MacOS/Cahokia"
"$cli" hero-thermo --states "$hero" "$minute"
"$cli" hero-minute "$minute"
uv run --no-project --with numpy --with pillow python minute_report.py "$minute"
```

The report requires ffmpeg with libx264. A second argument to the `hero-minute` command can select one pair (for example 20-40) or just the pressure test (test). Each run starts at rest. The two numbers are the smoothing width in metres and nominal buoyancy in thousandths of m/s². Each pair shares exactly the same initial thermodynamic fields.

The 384 × 384 × 300 solver uses 4 m cells, WENO-9 momentum and scalar fluxes, three-stage SSPRK and a mass-flux projection at each stage. Time steps target a maximum advective Courant number of 0.5 and end at 3 s frame boundaries. Saturation adjustment diagnoses liquid and buoyancy throughout. No surface forcing, radiation, wind or imposed velocity is applied. Natural entrainment comes from the resolved flow and numerical mixing. Enhanced entrainment adds conservative face diffusion of total water and liquid-water potential temperature. The diffusivity ramps up to 0.5 m²/s as the wetter cell reaches 0.01 g/kg liquid and fades to zero as the drier cell goes from 0.01 to 0.1 g/kg. This is an artificial mixing experiment.

`Minute.metal` and its RF01 dependencies compile into the app's `minute.metallib`; the solver creates normal Metal compute pipeline states and orders dependent buffer/texture dispatches with encoder memory barriers.

Each case stores 21 linear RGBA float32 studio previews (320 × 592) and a fixed vertical section (300 × 384, increasing height first dimension) with upper-face u and w in m/s, liquid in g/m³ and buoyancy in m/s². The previews sample the 4 m grid directly and share a fixed +1 stop display adjustment. The report highlights dilute liquid in teal. Its rim statistics sample the highest cell above 0.05 g/m³ in each section column reaching index 120 or higher. Section velocities describe local flow. They cannot establish a 3D parcel trajectory.
