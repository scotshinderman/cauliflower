# RF01 cloud simulation on Metal

This project simulates a stratocumulus layer in a 3.36 × 3.36 × 1.5 km domain. The Mac app shows liquid water path from above and vertical sections through the layer. A separate Metal renderer traces light through the 3D liquid field.

## Build and run

Use macOS with a Metal GPU, Xcode command line tools, CMake 3.20 or later and Python 3. Homebrew OpenVDB enables multi-field recording. Without it the app uses raw files. Run from the repository root.

```sh
b=/var/tmp/cloudsim-$(id -u)/weno
cmake -S . -B "$b" -DCMAKE_BUILD_TYPE=Release
cmake --build "$b" -j 3
ctest --test-dir "$b" --output-on-failure
open "$b/scenes/rf01/RF01.app"
```

Use a fresh build directory to avoid stale binaries and bundled recordings. To build only the simulator, app, renderer and available RF01 utilities, use `cmake --build "$b" --target rf01 -j 3`. Run its tests with `ctest --test-dir "$b" -R '^rf01_' --output-on-failure`.

## First run

1. In **Run Metal…**, choose 35 m for a quick check or 17.5 m for finer horizontal detail. Both grids use 5 m vertical spacing. Set the end time to 90 minutes to inspect the developing layer from minutes 40–90.
2. Scrub completed frames while the simulation runs. The guide on the map is movable. The saved section stays at its original position.
3. Use **Render…** for a progressive 3D preview or MP4 export. Running the solver alone does not render a movie.
4. To keep a run, enable **Record to disk** and select a destination. Include liquid density for rendering. Choose a checkpoint interval if you want to resume later. A VDB frame alone cannot restart the solver.

See [recording, physics and comparison runs](scenes/rf01/README.md) and the [solver and shader design](DESIGN.md).

## Command line

Run the binaries beside their generated Metal sources. The first argument is the end time in seconds. Use fresh output names for each run.

```sh
out="$b/scenes/rf01"
(cd "$out" && ./solve 60 coarse.bin)
(cd "$out" && RF01_INVERSION=1 ./solve192 60 fine.bin profiles.csv volumes)
(cd "$out" && ./deck volumes/0.lwc preview.png 896 128 39 64 2650)
```

| CMake target | Output | Purpose |
|---|---|---|
| rf01_viewer | RF01.app | Live controls, playback, disk recording and rendering |
| rf01_solve | solve | 96 × 96 × 300, 35 m horizontal |
| rf01_solve192 | solve192 | 192 × 192 × 300, 17.5 m horizontal |
| rf01_render | deck | Multi-scatter still from a density frame |
| rf01_convert, rf01_faces, rf01_resample | Same names | Optional OpenVDB conversion and checkpoint velocity tools |

Set `RF01_OPENVDB=OFF` in CMake to force raw recording. The independent Disney density preview is opt-in with `-DCLOUD_VDB=ON` and requires OpenVDB. Run `"$b/cloud_render" input.vdb frame.pfm` for the reference camera. Its analytic transport test is independent of RF01's renderer.

## Scope

The active solver uses WENO-9 transport, anelastic pressure projection, saturation adjustment and cloud-top radiative cooling. It is a reduced DYCOMS-II RF01 case. It does not reproduce the full PyCLES model or establish an exact match to the reference movie. The procedural sphere, hybrid replay and earlier convection experiments have been retired.
