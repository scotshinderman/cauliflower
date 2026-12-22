# Cahokia renderer

[Native build and render commands](BUILD.md#native-workflow) · [Graph viewer](README.md) · [Sampling modes](#path-sampling)

The procedural cloud and the Disney assembly share the Cahokia renderer. The atmospheric solvers have separate display and rendering code. CMake enables Cahokia by default and requires OpenVDB when enabled.

## Basic Billowy preview

[HeroVolume.cpp](HeroVolume.cpp) aligns all node volumes by their world origin on a fixed 864 × 540 × 544 grid. Its 0.48 renderer spacing is distinct from the 0.05 scene-unit VDB spacing. A change of node replaces the uploaded density while keeping the camera. The front and orbit kernels share the same lighting. Orbit rotates the rays with a fixed world-space sun. Reset uses the fixed front kernel for reproducible pixel values.

The viewer renders a draft during camera changes and refines it at rest. The central XY slice is independent of camera rotation. The [node map](Nodes.md) describes which grids supply each preview.

## Disney assembly render and test

From the repository root, after configuration and with the study in Downloads, run

```sh
b=/var/tmp/cahokia-native
cmake --build "$b" --target Cahokia -j4
bin="$b/Cahokia-study/native"
cli="$bin/Cahokia.app/Contents/MacOS/Cahokia"
v="$HOME/Downloads/wdas_cloud/wdas_cloud_half.vdb"
o="$HOME/Downloads/Cahokia-study/Viewer"
mkdir -p "$o"
"$cli" test "$v"
"$cli" assembly-render "$v" "$o/partial" .5 0 72 144
"$cli" assembly-render "$v" "$o/check" 0
"$cli" assembly-render "$v" "$o/masked" 1
python3 Cahokia-study/native/compare.py "$o"
```

The last command uses ffmpeg to decode the original reference PNGs and PPMs. For float comparisons add `--linear DIR` with the original check.pfm, partial.pfm and masked.pfm. The CLI writes linear RGB PFM and display RGB PPM. Filenames take a prefix, then the mask strength, then any requested Experiment 1 frames. Static output is always included.

## Disney assembly data flow

Recipe.cpp imports the existing placements. Assembly.cpp verifies the grid transform and samples the OpenVDB density with an accessor per task. Mask.hpp defines the folded simplex field. The maximum operation joins overlapping densities without doubling extinction. Negative X scale mirrors the spire. Guide mode displays the feather weight wherever the source has density.

Renderer.mm owns the Metal device, queue, pipelines, reusable output buffer and 3D textures. Lighting.metal integrates extinction and approximates multiple scattering using four orders plus fill from three directions. Compile-time specialization preserves the sky arithmetic of each original. Motion.metal optionally traces back through the Experiment 1 velocity field and samples the unwarped grid once. Image.cpp owns display encoding and file formats.

The assembly camera is orthographic. Full assembly resolution uses 800 × 500 × 719 R32F samples at 0.48 spacing. Animation adds 125 rows of sky above the cloud. Draft uses twice the spacing and rounds grid extents up. Its march steps and sampling differ, so compare references in full quality.

This study uses the [Disney cloud](https://www.disneyanimation.com/resources/clouds/) © 2017 Disney Enterprises, Inc., [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). Derived renders crop, transform, combine, optionally deform and relight that volume under the same license.

### Path sampling

The viewer and `disney-transport` command share Scatter.metal. The preview march is unchanged. Set CAHOKIA_SAMPLING in the launch environment to compare these modes.

| Value | Continuation | Sun visibility |
|---|---|---|
| diffusion (sparse viewer default) | HG for eight bounces, then diffusion where enclosed | binary until the field takes over |
| classic (dense and studio default) | HG | binary delta tracking |
| guide | sun and HG mixture | binary delta tracking |
| spatial | learned two-candidate resampling | binary delta tracking |
| deep | learned continuations at 16, 24, 40 and 72 collisions | binary delta tracking |
| ratio | HG | ratio tracking |
| short | HG | ratio tracking for two candidates, then binary |
| both | sun and HG mixture | ratio tracking |

Free flights use an 8-voxel segment with a padded local density upper bound. For shadow candidates, ratio tracking multiplies visibility by one minus density divided by the bound. Full ratio tracking uses unbiased roulette below 0.0001 pending contribution. The short option limits overhead on long paths.

The analytic guide tests four sunward points to estimate local optical depth at the first five interactions. Its mix fraction is 0.06 exp(-tau), disabled below 0.001. Both directional proposals use Henyey–Greenstein with g = 0.877. The throughput correction is the physical phase function divided by the full mixture PDF. The direct sun sample uses the incoming weight. This guide has no training pass or persistent cache.

On seed 999 at 64 spp in the studio camera, fractional shadows lowered equal-sample error but took more time. Compare equal-time results before choosing a mode for a sequence.

### Spatial guiding

`CAHOKIA_SAMPLING=spatial` collects the first four volume continuation directions per pilot path, grouped into 48-voxel cells with 24 direction bins per cell. A bin stores estimated downstream red radiance. The return excludes the direct shadow already resolved at the current vertex. The CPU reduces the pilot records, limits extreme training values and shrinks poorly sampled directions toward the local average. These adjustments affect only the proposal. Training is local to one render and its samples contribute to the image.

After at least eight pilot samples per pixel, the first four collisions each draw two HG candidates. The probability of selecting the first is its score divided by the sum of the two scores, bounded between 0.35 and 0.65. The selected continuation carries a weight of 1/(2p) for its selection probability p. Conditional on the two candidates this gives their arithmetic mean in expectation. Later collisions use ordinary HG. The guide stays fixed after training.

### High-order guiding

`CAHOKIA_SAMPLING=deep` uses the same two-candidate correction and the same 48-voxel cells.
Only continuations at collisions 16, 24, 40 and 72 change, so the first affected
sun connection is at order 17. Limiting decisions bounds the product of the
importance corrections even for paths that survive hundreds of bounces.
The guide uses a regularized RMS estimate of future red radiance per direction.
Only training returns are capped at 4. The renderer keeps the full contribution.

For the seed 999 test use the executable and saved run path described in the
variance section below. Supply a separate 512 × 320 sparse viewer reference.
The 384 spp sparse reference from `--timed-viewer` starts at sample 16384.
The four timed pairs use independent ranges starting at 32768, 40960, 49152 and 57344.

```sh
out="$HOME/Downloads/Cahokia-study/Disney-transport/tracer-999/deep"
mkdir -p "$out"
"$app" disney-transport --timed-deep "$out" "$hero" 10
python3 -B sampling_report.py --deep "$out" "$out/../sparse-2.pfm"
```

Both methods reuse the same resident sparse atlas and a common classic warm-up.
Each timer includes sky fill, flight bounds, allocations, pilot samples, histogram
construction, guiding and accumulation. Training resets each trial. Only batches
completed before the deadline count. The report checks identical pilot images,
measures linear RGB noise across the four independent repeats and compares
against the independent reference. When every run reaches 128 spp, it also
reports equal-sample noise. The displayed pair uses the first run for each method.

### Seed 999 shoulder study

The [reproduction commands](BUILD.md#animate-the-shoulder) use the edited seed 999 preset. Both passes render the fixed 1152 × 720 viewer camera with zero exposure offset and 75% filmic highlight compression. The interval count includes neither hold. For 96 intervals the renderer writes 97 frames and verifies the first against the static linear image.

The shoulderFlow kernel in Motion.metal uses four selected Mountain positions as guides. The right group expands and curls toward the camera, with staggered pulses for its three smaller lobes. The adjacent crown briefly lifts and stalls. Each frame traces a 3D coordinate field back to the original volume using 24 midpoint steps. The renderer samples the finished density once through that map. This carries both scales of billowy detail and the final sharpening along with the lobes. The baseline reuses the finished volume and carries existing detail only. The shot applies half the computed displacement to preserve its original amplitude. Disney assembly motion uses full displacement. Large stretches can enlarge the original features.

#### Growing fine billows on the moving shoulder

The optional pass operates after the inverse shoulder motion and before sampling the original fog. It projects the rest direction from inside the shoulder onto a plane facing up and forward. Three staggered layers of rounded caps expand in that chart. Fine relief grows more strongly on the larger caps. Position and onset come from a stable site hash, so no frame changes the population. The first frame has zero added displacement. A radial remap pulls existing density outward while preserving the original angular ordering and rolling motion.

The maximum displacement in the chart is 1.18 scene units. Its inner fade extends over 2 units, so the maximum inward slope of the displacement is 0.885. This keeps the inverse radial map increasing. The remap preserves existing connections in the continuous field, although occlusion and voxel sampling can still hide or reveal features. It does not create separate cloud particles or model condensation.

### Equal-time sampling test

Use the edited seed 999 volume from [the native workflow](BUILD.md#generate-an-exact-native-input). Run this test while the GPU is idle. The final argument to --timed-hero is the budget in seconds per mode per trial. Use a Python environment with NumPy and Pillow.

```sh
out="$study/Disney-transport/timed-999"
mkdir -p "$out/reference"
"$bin/Cahokia.app/Contents/MacOS/Cahokia" disney-transport --hero "$out/reference" "$hero" 1024
"$bin/Cahokia.app/Contents/MacOS/Cahokia" disney-transport --timed-hero "$out" "$hero" 15
python3 "$src/sampling_report.py" "$out" "$out/reference/path.pfm"
```

For a two-way comparison use `--timed-spatial` in place of `--timed-hero` and a new output directory. The guide starts empty on each run. Allocating buffers, tracing pilot paths, reducing their observations and using the learned distribution are all inside the timer. The same report script detects the pair.

The selected modes run twice, in reverse order on the second trial. Each trial has a separate random sample range disjoint from the first 1024 samples. Volume loading, a shared warm-up and file writes are outside the timer. Each mode pays for pipeline setup, brick bounds, tracing, readback and accumulation. The last completed batch of eight samples per pixel before the deadline supplies the image. A running GPU dispatch may finish slightly later.

The report saves comparison.png, timing.csv and errors.csv. It computes linear RGB RMSE over pixels where reference red exceeds 0.08, excluding the flat sky. The reference is itself noisy. The repeat_noise column estimates noise from the RMS of the two independent images' difference divided by sqrt(2). Neither measure establishes convergence for other cameras, clouds or environments.

## Scattering variance in the sparse viewer

Use an existing seed directory containing the Mountain points and both noise tables.
The last path component below identifies the stage. The command generates the sparse
volume from its inputs and does not read a density VDB.

```sh
key='999,1,2,0.25,1,30,0.75,1,2,3,7,3,0.9,2.01234,8,0,-1'
hero="$HOME/Downloads/Cahokia-study/Billowy/native/$key/Billowy/hero/chain/HERO_CLOUD.vdb"
out="$HOME/Downloads/Cahokia-study/Disney-transport/tracer-999/variance"
mkdir -p "$out"
"$app" disney-transport --variance "$out" "$hero" 160
python3 -B variance_report.py "$out"
```

Here `app` points to the built Cahokia executable. Run the report from this directory
with NumPy and Pillow. The classic viewer renders its usual image and replays each
sun connection using a separate random stream. Saving and restoring the original
stream keeps subsequent collisions and directions unchanged. The two visibility
estimates share the same scattering vertices, directions and camera jitter.

For each pixel and scattering band the report measures sample variance in linear
luminance. Half the mean squared difference between paired estimates measures the
conditional shadow variance. Subtracting this from total variance estimates the
contribution of the camera and scattering paths. The variance share for band X
is the sum of pixelwise Cov(X, total) divided by the sum of pixelwise Var(total).
These shares add to one. Visibility contributes within each band. The deterministic
sky and fill do not enter the variance. The mask selects pixels whose fill differs
from clear sky by more than 0.005 in any linear RGB channel. Only the visualization
pools neighboring variances. A diagnostic run spends extra time replaying shadows,
so use --timed-viewer for speed comparisons.

### Interior diffusion for the sparse viewer

Select Path trace with a sparse native volume to use diffusion by default.
Launch with `CAHOKIA_SAMPLING=classic "$app"` for the full random walk. The first eight scattering
events use classic transport. At each subsequent collision, the tracer checks
the local RMS transmittance over 26 directions out to 48 density voxels.
Open directions raise the RMS. Above 0.30 the walk continues explicitly,
including along thin edges. Otherwise the field supplies sunlight at the
current collision and all later orders. Sky and fill stay unchanged.

[Diffusion.metal](Diffusion.metal) uses eight coarse cells per resident brick.
It integrates sunlight with reduced extinction, exchanges directional intensities
over 26 links for 128 iterations and passes light across empty gaps. The tracer
interpolates mean radiance, the first angular moment and the escape statistic.
The fixed iteration count and angular approximation introduce bias. The field
uses the viewer's fixed sun and grid. Rebuild it when density or lighting changes.

With the same seed 999 inputs as the guiding comparison, run from this directory.

```sh
out="$HOME/Downloads/Cahokia-study/Disney-transport/tracer-999/diffusion"
mkdir -p "$out"
MTL_DEBUG_LAYER=1 "$app" test --sparse "$hero"
"$app" disney-transport --timed-diffusion "$out" "$hero" 10
python3 -B sampling_report.py --diffusion "$out" "$out/../sparse-2.pfm"
```

Each of four alternating pairs shares the resident density and common warm-up.
Each hybrid timer includes a fresh solve. At 512 × 320 the solve averaged
0.454 s for 331,304 cells. Mean spp rose from 143.5 to 294.5 and linear RGB
noise fell from 0.08784 to 0.03336. Against the independent 384 spp reference,
pixel RMSE fell from 0.10266 to 0.06373. For broad shading the report also
averages trials and RGB channels over 8 × 8 patches, selecting reference
patches above row background by 0.02. Patch RMSE rose from 0.00923 to
0.01049. The reference itself has sampling noise.

### Xcode GPU captures

Run Cahokia with GPU Frame Capture enabled for Metal. Open the Metal capture
popover, choose a scope and arm the capture before triggering the operation.
Idle windows submit no frames. [MetalCapture.hpp](MetalCapture.hpp) registers
four persistent queue scopes at startup.

| Scope | Trigger and extent |
|---|---|
| Cloud Generation | Regenerate with a new seed or select an uncooked sparse node. Captures the missing stages through the requested node. Cache hits skip this scope. |
| Preview Rendering (default) | With Path trace off, reset the camera to capture one image including all strips. A drag may capture a draft. The sky and fill pass also uses this scope. |
| Diffusion | Start Path trace on a sparse native volume using default sampling. Captures field construction and all solver iterations. |
| Path Tracing | Start or continue a trace. Captures the next progressive batch including all continuation dispatches. The first batch also builds flight bounds. |

A cancelled operation closes its scope early. Let the render finish without
moving the camera when inspecting a complete pass.
