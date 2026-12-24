# Cloud tools on Metal

## Procedural clouds

Start with the [Cahokia graph viewer and pipeline](Cahokia-study/native/README.md). The native chain generates HERO_CLOUD from seeded points, shapes the volume with billows and wisps, and renders it with Metal. Build from this directory using the [native workflow](Cahokia-study/native/BUILD.md#native-workflow). The app executable is also its command line.

* [Render a VDB and compare sampling modes](Cahokia-study/native/BUILD.md#render-a-volume)
* [Reproduce the two seed 999 shoulder animations](Cahokia-study/native/BUILD.md#animate-the-shoulder)
* [Optional Houdini reference workflows](Cahokia-study/README.md)

The atmospheric models below run independently of the procedural graph.

## RF01 and BOMEX

The Mac app simulates a stratocumulus layer (RF01) or scattered trade-wind cumulus (BOMEX). It shows liquid water path from above and a central vertical section. A separate Metal renderer traces light through the 3D liquid field.

## Build and run

Use macOS with a Metal GPU, Xcode command line tools, CMake 3.20 or later and Python 3. Homebrew OpenVDB enables multi-field recording. Without it the app uses raw files. Run from the repository root.

```sh
b=/var/tmp/cloudsim-$(id -u)/weno
cmake -S . -B "$b" -DCAHOKIA=OFF -DCMAKE_BUILD_TYPE=Release
cmake --build "$b" -j 3
ctest --test-dir "$b" --output-on-failure
open "$b/scenes/rf01/RF01.app"
```

CMake builds one app per project, `RF01` and `Cahokia`. Each app is also its own command line and carries its shaders in `default.metallib`. `-DCAHOKIA=OFF` leaves Cahokia out, and with it the OpenVDB requirement. Run only the RF01 tests with `ctest --test-dir "$b" -R '^rf01_' --output-on-failure`.

## BOMEX trade-wind cumulus

In **Run Metal…**, select **BOMEX**. Defaults are 192 × 192 × 300, 33.33 m horizontal spacing, 10 m vertical spacing and six simulated hours. The 96² option halves horizontal resolution in the same domain. The camera looks up 12° from 240 m altitude. **Render…** controls its tilt, heading and view width at 3 km range. Use **Open run…** to load a saved density sequence.

To run the same fine-grid case in a batch, start at the repository root after building. Use a new run directory. The movie command requires ffmpeg.

```sh
rf01="$b/scenes/rf01/RF01.app/Contents/MacOS/RF01"
r="$HOME/Downloads/BOMEX-192"
mkdir -p "$r"
"$rf01" bomex 360 "$r/run" > "$r/simulation.log"
python3 scenes/rf01/render-bomex.py "$rf01" "$r/run" "$r"
"$rf01" view "$r/run"
```

The driver writes plot snapshots and lossless LZFSE liquid density every 30 seconds, profiles every five minutes and full checkpoints every half hour. The log reports mean LWP in g/m² and the area fraction with LWP above 1 g/m². Resume to an absolute end minute with `RF01 bomex 360 NEW_DIR checkpoint=FILE.rf01`. The movie script accepts `--start` and `--end` in model seconds and `--follow` to render as frames arrive.

The sounding and forcing in `scenes/rf01/bomex.metal` follow PyCLES InitBomex, ForcingBomex and SurfaceBomex. The model includes wind shear, geostrophic forcing, ocean fluxes, subsidence, prescribed cooling and drying, and damping in the top 600 m. It shares RF01's anelastic projection, WENO-9 and saturation adjustment. Differences from the PyCLES case include the constant virtual potential temperature reference, liquid potential temperature prognostic variable and implicit turbulent mixing. The periodic domain moves at −6.68 m/s. The perspective renderer samples up to 9 km, so distant structures may repeat.

### Weak wind close-up

The optional batch variant halves both horizontal dimensions to 3.2 km. At 192² × 300 this gives 16.67 × 16.67 × 10 m cells. Initial wind, wind shear, moving frame velocity, geostrophic wind and friction velocity use 16% of standard BOMEX values. Surface heat and moisture fluxes stay fixed. This is a sensitivity experiment. Its results cannot isolate the effects of grid, domain, frame cadence and wind individually.

Run from the project root after building. Use a new destination for each batch. This variant writes lossless liquid frames and plots every 10 seconds without restart checkpoints. The app can play a batch using the command below. The live BOMEX preset still runs the 6.4 km case.

```sh
rf01="$b/scenes/rf01/RF01.app/Contents/MacOS/RF01"
r="$HOME/Downloads/BOMEX-close"
mkdir -p "$r"
"$rf01" bomex 60 "$r/hour" calm=1 > "$r/hour.log"
"$rf01" view "$r/hour"
python3 scenes/rf01/track-bomex.py "$rf01" "$r/hour"
```

The last command ranks connected bodies using duration, liquid mass and estimated separation. `RF01 clouds` labels face-adjacent voxels above 0.01 g/m³, joins horizontal seams and links consecutive bodies by shared voxels. Splits and mergers can change the identity of a tracked cloud. The gap estimate uses equivalent circular footprints. IDs depend on the run. For example, the first close-up used the following command.

```sh
python3 scenes/rf01/track-bomex.py "$rf01" "$r/hour" --out "$r/isolated" --track 1904 --start 1260 --end 2020 --yaw 60 --distance 1220 --height 425 --tilt -15.5 --span 3100 --width 1024 --samples 256 --fps 8
```

The eye follows a smoothed horizontal liquid mass centroid. Pitch, heading and focal length stay fixed. The full volume participates in light transport. Camera rays fade to sky over the last 300 m of a 2.5 km sightline to avoid showing multiple periods of cloud. A gap in visible condensate does not establish a break in airflow.

## RF01 first run

1. In **Run Metal…**, choose 35 m for a quick check or 17.5 m for finer horizontal detail. Both grids use 5 m vertical spacing. Set the end time to 90 minutes to inspect the developing layer from minutes 40–90.
2. Scrub completed frames while the simulation runs. The guide on the map is movable. The saved section stays at its original position.
3. Use **Render…** for a progressive 3D preview or MP4 export. Running the solver alone does not render a movie.
4. To keep a run, enable **Record to disk** and select a destination. Include liquid density for rendering. Choose a checkpoint interval if you want to resume later. A VDB frame alone cannot restart the solver.

See [recording, physics and comparison runs](scenes/rf01/README.md) and the [solver and shader design](DESIGN.md).

## Command line

The app executable takes a command. Without one it opens the window. `solve` takes the end time in seconds. Use fresh output names for each run.

```sh
rf01="$b/scenes/rf01/RF01.app/Contents/MacOS/RF01"
"$rf01" help
"$rf01" solve 60 coarse.bin
"$rf01" solve 60 fine.bin cells=192 inversion=1 profiles=profiles.csv volumes=volumes
"$rf01" render volumes/0.lwc preview.png 896 128 39 64 2650
"$rf01" view coarse.bin fine.bin volumes=volumes
```

| Command | Purpose |
|---|---|
| view | Open the window on saved recordings or a BOMEX batch |
| solve | Run RF01 at 96 × 96 × 300 (35 m), or 192 × 192 × 300 (17.5 m) with `cells=192` |
| bomex | Run BOMEX, or the weak wind close-up with `calm=1` |
| clouds | Label and link connected clouds in a BOMEX batch |
| render | Render a multi-scatter still from a density frame |
| plots | Save a recording's plots as PNG |
| convert, faces, resample | Write OpenVDB from raw frames or checkpoints. Needs OpenVDB |
| weno | Compare the interpolation with PyCLES. Needs a PyCLES checkout |

`solve` and `bomex` without an output only check the solver. Set `RF01_OPENVDB=OFF` in CMake to force raw recording.

## Scope

The RF01 case uses WENO-9 transport, anelastic pressure projection, saturation adjustment and cloud-top radiative cooling. It is a reduced DYCOMS-II RF01 case. It does not reproduce the full PyCLES model or establish an exact match to the reference movie.
