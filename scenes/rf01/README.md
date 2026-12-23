# DYCOMS-II RF01 in Metal

The [Caltech post](https://climate-dynamics.org/pycles-a-new-open-source-atmospheric-les-code/) identifies RF01. The [movie description](https://vimeo.com/147025160) specifies ninth-order WENO for all advected variables. The observable is a plan view of liquid water path, LWP = 1000 Σ ρ q_l Δz in g/m². Different vertical structures can produce the same pixel.

## Recording and resuming in RF01.app

Build from the repository root and use the app in the build directory.

```sh
b=/var/tmp/cloudsim-$(id -u)/cmake-rf01
cmake -S . -B "$b" -DCMAKE_BUILD_TYPE=Release -DCLOUD_VDB=OFF
cmake --build "$b" --target rf01 -j 3
ctest --test-dir "$b" -R '^rf01_' --output-on-failure
open "$b/scenes/rf01/RF01.app"
```

In **Run Metal…**, enable **Record to disk** and choose a parent folder. Each run creates a unique RF01 subfolder with `run.json`. Choose a persistent folder for work you want to keep. Without disk recording, the original compressed in-memory preview remains available until the run is replaced or the app exits.

* **End time** uses absolute simulated minutes. **Start at**, **Capture every** and **Checkpoint every** use whole simulated seconds. For minutes 40–45, set end to 45, start to 2400 and interval to 5. This yields 61 field samples. At 192² × 300, each raw scalar is 44.24 MB per sample. The estimate is the uncompressed size. Actual VDB size varies with the fields.
* **Frame format → OpenVDB** writes one file for each capture with only the selected grids. Numbering starts at zero in each run folder, including after restart. Names use at least four digits, e.g. `rf.0000.vdb`, `rf.0001.vdb`, `rf.1000.vdb`. Each grid includes `rf01_frame` and absolute `rf01_seconds` metadata. At a start of 2400 s and 5 s spacing, frame 1000 corresponds to 7400 s if the run continues that long. The viewer uses recorded time and can also open older density-only files named by second.
* The scalar grids are `density` (liquid mass density in kg/m³), `theta_l` (liquid potential temperature in K), `qt` and `ql` (total and liquid water mass fractions in kg/kg). The common transform maps cell centers to metres. **Velocity (U, V, W)** writes `vel`, a float32 three-component OpenVDB staggered vector grid in m/s. For cell (i,j,k), its positive face samples are vel.x(i+1,j,k), vel.y(i,j+1,k), vel.z(i,j,k+1). Both horizontal seam faces are included. Use staggered interpolation for a centered velocity. All fields keep float32 precision.
* **Raw (separate files)** keeps the original per-second file names and extensions `.lwc`, `.u`, `.v`, `.w`, `.theta_l`, `.qt` and `.ql`. These are little-endian float32 arrays of shape (300, width, width) in z, y, x order, x fastest, with velocities on positive faces. CMake enables OpenVDB by default when installed. The standalone shell build and builds with `-DRF01_OPENVDB=OFF` use raw output only.
* To convert a raw sequence, use `"$b/scenes/rf01/rf01_convert" RUN_DIRECTORY NEW_VDB_DIRECTORY`. This numbers numeric liquid frames in chronological order, checks every decoded sample against its source and leaves the originals untouched. **Open run…** and the CMake `deck` executable accept both formats with OpenVDB enabled.
* **Render… → Open run…** reads liquid frames from a run directory on demand. Include **Liquid density** if you want volume rendering. The main plot timeline still updates every 30 seconds, plus the restart instant. The renderer uses the actual capture times.
* Checkpoints are independent of field selection. A nonzero checkpoint interval saves at the recording start, on that cadence and at normal completion. Zero disables them. Checkpoint-only recording is supported. **Stop** leaves previously completed files intact. A partial file is never a valid checkpoint.
* Choose **Restart from checkpoint…** in the run panel and select a single `.rf01` file. It stores the full float32 face mass fluxes, scalar state, reference column, model time, grid and solver settings with SHA-256 checksums. The app restores the physics and locks those controls. Change the absolute end time or the output schedule as needed. Enable disk recording for the continuation to write a new folder. The capture schedule stays anchored to the entered start time, skipping events before the restored instant. New event boundaries may shorten adaptive timesteps, so keep schedules unchanged for exact comparisons.

The `rf01_recording` test compares an uninterrupted simulation with a restart between plot frames, checks that damaged state is rejected, and reopens the disk sequence for movie export. Set `RF01_TEST_FINE=1` to test the larger grid.

## Evolving a single cloud

[tower.mm](tower.mm) and [tower.metal](tower.metal) run one cloud on this solver. Cahokia uses it for **Animate…**, and it also runs alone from the build's `scenes/rf01` folder:

```sh
"$cli" hero-thermo HERO_CLOUD.vdb "$form"   # $cli is the Cahokia executable
./tower96 NEW_DIRECTORY 60 every=1 form="$form/target.f32"
```

* The flow uses 16 m cells. Three material maps follow each bit of air back to where it started, so the 4/3 m density moves without blurring.
* Where the flow has stretched the original too far, multi-octave cellular billows grow through it. `start` and `stop` set that range of distortion, `relief` their height, and `tint=1` colours them.
* `expansion` swells the cloud in slowly changing lobes. `updraft`, `warmth` and `lapse` control the rise.
* The first 60 seconds look best. Later the new billows look too smooth and then appear to dissolve in.
* `defaults` in tower.mm lists every setting. Each run saves its own in `run.json` and its measurements in `stats.csv`. Without `form`, a warm source feeds a new cloud from below.

`rf01_tower` checks that a given shape is reproduced and that the fed cloud rises.

## Checkpoint velocity tools

With OpenVDB enabled, run these programs from the build folder beside the shaders. Each destination must be new.

* `./rf01_faces NEW_DIRECTORY START.rf01 END.rf01` exports stored face velocities from chronological checkpoints.
* `./rf01_resample START.rf01 END_MINUTE NEW_DIRECTORY` advances the simulation from a checkpoint on a 30-second boundary and records velocity every 30 seconds.

## Running the experiment

The shell examples below use a compatibility wrapper around CMake with raw output. Use the CMake build above for VDB support.

From the repository root on a Mac with Metal and a C++17 compiler, use the following commands. The reference interpolation test additionally needs ~/dev/pycles or PYCLES set to its checkout.

```sh
sh scenes/rf01/test.sh
out=/var/tmp/cloudsim-$(id -u)/rf01
sh scenes/rf01/build.sh "$out"
(cd "$out" && ./solve 7200 spin.bin > spin.log)
python3 scenes/rf01/verify.py "$out/spin.bin"
sh scenes/rf01/build.sh "$out" "$out/spin.bin"
RF01_TEST=1 "$out/RF01.app/Contents/MacOS/RF01"
open "$out/RF01.app"
```

A build with a recording starts halfway through and plays at eight snapshots per second. Each snapshot spans 30 simulated seconds. Pause or drag the slider to inspect a particular time. Departure switches the left view to liquid water path relative to the current horizontal mean. Its range stays fixed at ±30 g/m². The dashed line marks row 48 of 96, shared by both right panels. Blue indicates descent and orange ascent. The two sections have the same physical aspect ratio as the domain. Peak speed is the absolute vertical maximum anywhere in the volume. Colors saturate beyond the labeled display ranges.

**Run Metal…** opens the setup panel. The 35 m and 17.5 m grids share a 3.36 km square footprint and 300 layers of 5 m. Duration, maximum timestep, target CFL, perturbation amplitude, sensible and latent heat fluxes, cloud-top radiation and inversion cooling are adjustable before launch. The default is the original physics with extra inversion cooling off. The progress bar tracks simulated time. The slider scrubs completed frames. Stop ends the integration after the current step. Replay saved discards the in-memory live run and restores the original recordings. The 3D sequence is prerendered and disabled during live playback. To export the same plots without controls, create a directory and run `"$out/viewer" "$out/spin.bin" DIRECTORY`.

**Render…** opens the progressive volume renderer. Choose the saved inversion volumes or frames from the current live run or a disk recording. Scrub to a frame, set the camera, sun, scattering and exposure, then save a PNG or export a uniformly spaced range as MP4. Saved inversion volumes live in `volumes/` next to RF01.app.

## Implemented model

* The Metal state has 96² or 192² horizontal cells, 300 levels, 35 m or 17.5 m horizontal spacing and 5 m vertical spacing. Pressure is cell-centered. Each cell stores the mass flux through its positive x, y and z faces. The horizontal boundaries wrap and both lids are impermeable. A hydrostatic constant virtual potential temperature profile supplies pressure and mass density.
* Each stage solves div(ρ₀ grad φ) = div M and subtracts ρ₀ grad φ. The horizontal FFT uses three 32-point or 64-point transforms per line and a radix-3 combination. A tridiagonal solve in height uses the discrete horizontal eigenvalues. Direct integration handles the horizontally uniform mode. A manufactured gradient plus horizontal shear tests the result.
* Conservative flux differences use generated ninth-order WENO face reconstruction for all three velocities, liquid potential temperature and total water. Momentum transport uses centered two-point interpolation of the advecting mass flux to staggered control volumes. Vertical stencils extend scalar and horizontal velocity values constantly, with zero exterior normal velocity. The integrator uses three-stage SSPRK, a 4 s timestep cap and a target Courant number of 0.55 based on the previous step. The solver checks divergence and finite state after each step.
* Initialization follows the RF01 inversion and moisture jump, with seeded temperature perturbations below 200 m. Each stage diagnoses liquid via a saturation solve with linearized latent heating. Virtual temperature perturbations drive buoyancy relative to the horizontal mean. The cloud flux at each level is 70 exp(−85 L_above) + 22 exp(−85 L_below) W/m² for paths in kg/m². The divergence of this flux cools the top and warms the base. Surface fluxes, drag in the moving frame and scalar subsidence are active. There is no imposed cloud pattern.
* This is a reduced RF01 experiment. PyCLES moist entropy, its full reference-state inversion, Coriolis, free-tropospheric radiation, precipitation and explicit subgrid closure are absent. The dynamical model and the standalone column test use slightly different saturation and density approximations. The movie resolution is unknown. Features near a few horizontal cells are poorly resolved.
* solve runs projection, passive translation, constant preservation and radiation budget checks before integrating. Its numeric log columns are seconds, LWP mean and spatial standard deviation in g/m², peak absolute vertical speed in m/s, peak mass divergence in kg/m³/s and wall seconds. verify.py recomputes LWP from each saved section and reports spatial correlations along both grid axes. These checks establish internal consistency. Quantitative validation against PyCLES profiles remains open.

## Independent numerical checks

Run `sh scenes/rf01/test.sh` on a Metal Mac. Set PYCLES to a local [PyCLES checkout](https://github.com/pressel/pycles) if it lives outside ~/dev/pycles. Tested with df39365454195100f5e39281f16f7af933164351. The reference header is needed only for testing. Build products go to /tmp.

* generate.py derives the face polynomials and integrated squared derivative matrices with exact fractions. A sum of squares and a local offset protect small fluctuations in FP32. The 5040 factor preserves the PyCLES smoothness scale relative to epsilon. check.mm compares 65,536 GPU results with the double C function on recentered input. This isolates a single upwind face reconstruction. Boundary accuracy and temporal convergence still need systematic refinement tests.
* check.metal solves for saturated temperature by bisection using the RF01 liquid potential temperature definition from Initialization.pyx. The static column uses a constant virtual potential temperature hydrostatic approximation and a simple vapor pressure fit. It omits perturbations. The 5, 2 and 1 m checks probe quadrature sensitivity. Agreement across grids says nothing about reference-state bias.

## Horizontal refinement comparison

The default executable uses 96 × 96 × 300. The second executable uses 192 × 192 × 300. The domain remains 3360 × 3360 × 1500 m. For every 35 m temperature perturbation the finer run uses the same value in all four 17.5 m children. The original section passes through row 48 at y = 1697.5 m. Its fine equivalent averages rows 96 and 97. Tridiagonal coefficients use the new horizontal spacing, and the horizontal transform uses 3 × 64 instead of 3 × 32. Both runs use the same adaptive step rule, so their steps need not coincide.

To reproduce the paired build with an existing baseline, run the following from the project root. The reference argument is optional. It uses only the map area of the supplied 1354 × 1024 recording. Its plot is rescaled to square physical coordinates. No reference pixels enter the solver.

```sh
base=/var/tmp/cloudsim-$(id -u)/rf01/spin.bin
out=/var/tmp/cloudsim-$(id -u)/rf01-pair
sh scenes/rf01/build.sh "$out" "$base"
(cd "$out" && ./solve192 7200 fine.bin > fine.log)
python3 scenes/rf01/verify.py "$out/fine.bin" 192
python3 scenes/rf01/compare.py "$base" "$out/fine.bin"
sh scenes/rf01/reference.sh "$HOME"/Downloads/Screen\ Recording\ 2026-12-13\ at\ 11.59.34*AM.mov "$out/reference"
sh scenes/rf01/build.sh "$out" "$base" "$out/fine.bin" "$out/reference"
RF01_PAIR=1 RF01_TEST=1 "$out/RF01.app/Contents/MacOS/RF01"
open "$out/RF01.app"
```

PyCLES shows both model grids and the reference in an approximate blue-to-white palette sampled from the captured legend. The plotted colors approach white at about 80 g/m² even though the legend continues higher. This mode maps model minutes 40–90 to clip seconds 6–12.67 and loops the clip outside that range. The timing is illustrative. Use Water path for the full 0–120 g/m² range and Sections to inspect vertical motion and cloud liquid. The 35 m and 17.5 m tabs show the map and sections together for each run. A live run replaces the left panel only.

compare.py averages the fine LWP onto the original cells before computing RMS differences at 70 m separation and correlation after one minute. It averages the section onto the original columns before estimating RMS vertical speed and the fraction of pairs 140 m apart with opposite sign and both speeds above 0.4 m/s in the 600–840 m layer. These are diagnostics of motion and structure. Neither vertical speed nor a projected liquid field alone determines vorticity.

### What the upstream repository establishes

The local pressel/pycles checkout at df39365 has an RF01 generator in generate_namelist.py, initialization in Initialization.pyx, forcing in Forcing.pyx, surface fluxes in Surface.pyx and radiation in Radiation.pyx. The RF01 defaults found across the 134 unique generator blobs in the available Git history use 96 × 96 × 300 with 35 × 35 × 5 m spacing and transport orders 5 or 7. At badd533 the visualization interval was 10 s and VisualizationOutput.pyx wrote column liquid. At df39365 visualization is effectively disabled. The Vimeo caption identifies order 9. I found no archived input deck or checkpoint tied to the movie, so neither the movie resolution nor frame cadence is established by those defaults.

The playback rate control offers 4, 8 and 15 frames/s. At 15 frames/s the PyCLES panel plays at the speed of the screen capture. This still does not establish a shared physical time axis. The saved comparison opens in the PyCLES tab at 8 frames/s. Scrubbing outside 40–90 minutes disables the loop.

### Results over minutes 40–90

| dx | RMS vertical speed | Opposing pairs | 60 s LWP correlation |
| --- | --- | --- | --- |
| 35 m | 0.589 m/s | 4.41% | 0.896 |
| 17.5 m | 0.587 m/s | 6.64% | 0.894 |

The opposing-pair fraction changed from 3.49% to 8.10% over minutes 40–60 and from 5.02% to 5.68% over minutes 60–90. Both windows include minute 60. This is one spatial section of a single realization. Adjacent ascent and descent are consistent with overturning but cannot prove rotation. The horizontal WENO reconstruction in this model still uses a two-point average of advecting momentum flux. PyCLES Csrc/momentum_advection_weno.h uses interp_8 to collocate the advecting velocity in its standard WENO-9 routine. The upstream thl branch commit acac4a1 addresses RF01 perturbations and radiation for thli in June 2017, after the 2016 article.

### Visual gap comparison

Run `python3 scenes/rf01/gaps.py "$out/compare.mp4"` on the 1600 × 720 three-panel export. This uses ffmpeg to average each square map to 96 × 96 pixels, then takes the darkest tenth by red value (including ties) in each frame. The median side of the largest axis-aligned square contained in this set is 245 m, 210 m and 315 m for the original, fine and captured plots respectively. No edges are joined. This measures broad dark areas in the rendered plots, with 35 m quantization, palette and video compression uncertainty. Dark pixels do not necessarily indicate clear sky. The comparison covers one 6.67 s excerpt of the recording with unknown model time.

```sh
mkdir -p "$out/plots"
"$out/viewer" "$base" "$out/plots" "$out/fine.bin" 4 "$out/reference"
ffmpeg -framerate 8 -start_number 80 -i "$out/plots/%04d.png" -frames:v 101 -c:v libx264 -crf 15 -pix_fmt yuv420p -movflags +faststart "$out/compare.mp4"
```

## Inversion cooling test at 17.5 m

This test restores the third flux term from RadiationDyCOMS_RF01 in PyCLES Radiation.pyx. The two liquid-dependent terms stay unchanged. Let zi be the upper face of the highest cell in each column with total water above 8 g/kg. For d = max(z − zi, 0) the added flux is ρ(zi) × 1004 × 3.75e−6 × d^(1/3) × (zi + d/4) W/m², using the density at the selected cell center. Columns without a moist layer skip the extra term. Its vertical divergence cools the air above the moisture jump. No new perturbations are added. The initial check moves that jump in a second column while holding liquid fixed, comparing GPU tendencies against independent CPU face fluxes.

The June 2017 thl branch changes include initial perturbations and updating liquid-ice potential temperature with heating divided by moist heat capacity and Exner function. The baseline already applies ±0.05 K below 200 m and the corresponding two-term radiative tendency with constant 1015 J/kg/K. The updated experiment retains that constant and a liquid-only approximation. It is not a full reproduction of thli or entropy PyCLES.

The local generator takes the case name as a positional argument. Set radiation.use_RRTM to false for the analytical RF01 scheme. The local scalar_transport.order and momentum_transport.order defaults are 5. The movie identifies ninth order, retained here. The local Smagorinsky iles option includes a shallow surface contribution in Csrc/sgs.h. Metal has no explicit subgrid diffusion.

### Reproduction

```sh
out=/var/tmp/cloudsim-$(id -u)/rf01-inversion
pair=/var/tmp/cloudsim-$(id -u)/rf01-pair
sh scenes/rf01/build.sh "$out"
(cd "$out" && RF01_INVERSION=1 ./solve192 7200 inversion.bin profiles.csv volumes > inversion.log)
RF01_PAIR_FINE=1 sh scenes/rf01/build.sh "$out" "$pair/fine.bin" "$out/inversion.bin" "$pair/reference"
python3 scenes/rf01/organization.py "$pair/fine.bin" "$out/inversion.bin"
python3 scenes/rf01/compare.py "$pair/fine.bin" "$out/inversion.bin" --fine-pair
python3 scenes/rf01/verify.py "$out/inversion.bin" 192
python3 scenes/rf01/summarize.py "$out/profiles.csv"
```

Left is the original fine run, center the extra cooling and right the retimed PyCLES clip. On maps, drag the guide to change its position. Double-click to reset it. Teal ticks identify the recorded section at 1697.5 m. The guide is a visual overlay. It does not resample the stored slice.

### 3D light transport

The optional output directory contains little-endian float32 liquid mass density in kg/m³ with x fastest. The archive samples every five minutes plus every 30 seconds in minutes 40–90. The exporter checks every column against LWP before publishing the file. For the 192 × 192 × 300 volume only, build and run as follows.

```sh
sh scenes/rf01/deck-build.sh "$out/render"
(cd "$out/render" && ./deck ../volumes/3600.lwc hour.png 1280 1024 35 64 2880)
```

Arguments after the paths are image width, paths per pixel, downward angle in degrees, maximum scattering events and horizontal field width in metres. An orthographic camera sees a horizontally periodic layer. Only liquid from the simulation contributes. There is no added noise. Assume 10 μm effective droplet radius, conservative scattering, an approximate delta-Eddington reduction of a Henyey–Greenstein phase with g=0.85, a directional sun and sky/ocean boundary radiances. Backward delta tracking samples collisions. Each event estimates direct sun visibility from a 3D transmission cache and draws a new direction. Russian roulette starts after ten events. This is a visualization with assumed lighting, not a radiometric measurement.

## Source map and regression checks

* **viewer.mm** owns playback, controls and handoff between the worker and the UI. **RunPanel.mm** edits a copy of the launch settings. **Canvas.mm** owns drawing, comparison geometry, the guide and offline plot export. **Viewer.hpp** declares the UI interfaces.
* **live.mm** builds twice to isolate the two grid sizes. The CLI in **solve.mm** and the live worker both advance **integrate.hpp**, **sim.hpp** and **engine.hpp**. The pressure and flow kernels are unchanged by the viewer refactor.
* **snapshot.hpp** defines the two fixed-size recording layouts. **capture.hpp** and **profiles.hpp** reduce the complete 3D state at snapshot boundaries. **organization.py** measures low-LWP area and spatial variance after periodic block averaging.
* **deck.mm** and **deck.metal** render a single volume. **render-sequence.sh** renders the 40–90 minute loop from an existing volume directory and runs ffmpeg. RF_FILTER=1 enables a spatial filter on linear radiance. Still and movie use 4096 and 512 paths per pixel respectively. The app reads the saved PNG sequence.

To include the 3D tab, pass the frames directory as the fifth argument to build.sh. Use an output directory with its own name to preserve earlier bundles.

```sh
RF01_PAIR_FINE=1 sh scenes/rf01/build.sh "$out" "$pair/fine.bin" "$out/inversion.bin" "$pair/reference" "$out/frames"
sh scenes/rf01/test-viewer.sh "$out"
```

The test runs the solver at both widths, restores the saved timeline, exercises the guide and loop, checks the 101 images in both sequences and compares the default live frame at 30 seconds byte-for-byte with a fresh command-line run. Independent historical binaries can differ at floating-point roundoff.
