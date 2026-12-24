# Native procedural clouds

Cahokia builds a cloud from a seed, stores points and noise tables on disk, and generates and renders sparse volumes on Metal. The graph viewer opens at **HERO_CLOUD**, the finished fog grid. The native workflow runs without Houdini, captured noise tables, Disney assets or an atmospheric simulation.

[Build and run](BUILD.md#native-workflow) · [Node map](Nodes.md) · [Renderer](renderer-notes.md) · [Animation commands](BUILD.md#animate-the-shoulder)

## Quick start

Run from the repository root on a Mac with Metal, Xcode including the Metal compiler, Python 3, CMake 3.20+ and Homebrew OpenVDB. Use a fresh build directory if switching generators.

```sh
cd ~/dev/cauliflower
b=/var/tmp/cahokia-xcode
cmake -S . -B "$b" -G Xcode -DCAHOKIA=ON
cmake --build "$b" --config Release --target cahokia_native -j4
ctest --test-dir "$b" -C Release -R '^cahokia_core_checks$' --output-on-failure
bin="$b/Cahokia-study/native/Release"
open -n "$bin/Cahokia.app"
"$bin/Cahokia.app/Contents/MacOS/Cahokia" help
```

One `libcahokia_core` library contains the native algorithms, UI, and command implementations. The app executable is also the CLI: `Cahokia.app/Contents/MacOS/Cahokia <command> ...`. For example, use `seed-noise`, `shape-generate`, `mountain`, `billowy`, `hero`, and `billowy-preview`; `help` lists the full command set. The viewer dispatches generation stages directly through that same library. Metal stages use compute pipelines and explicit dispatch barriers; point and OpenVDB operations remain host-side.

The first launch can generate seed 42 from scratch. Select a node to inspect its output. Drag to orbit, Shift-drag to pan and scroll to zoom. The app keeps the volume camera when switching stages. Use **Compare → Same node · Preview** to compare a trace with the interactive march.

## From seed to HERO_CLOUD

[Billowy.json](Billowy.json) describes the 28-node graph. [SeedRun.mm](SeedRun.mm) groups its work into eleven steps. Several graph nodes expose intermediate data or settings and share files. Selecting a node loads a cached stage. **Generate** runs the pipeline through its final output.

| Stage | How it shapes the cloud | Source |
|---|---|---|
| Noise tables | Generate deterministic gradient, permutation and flow tables. | [SeedNoise.cpp](SeedNoise.cpp) |
| Cloud Shape Generate | Scatter sphere guides across generations, merge close points and enforce the floor. Each row stores X, Y, Z and radius. | [ShapeGeometry.hpp](ShapeGeometry.hpp) |
| Mountain and VDB from Particles | Offset X and Z, preserve height and radius, then rasterize spheres through a signed distance field into fog. | [Mountain.cpp](Mountain.cpp), [Fog.cpp](Fog.cpp) |
| Cloud Clip 5 and first density profile | Cut the base, rebuild the surface and redistribute density from core to rim. | [DensityProfile.cpp](DensityProfile.cpp) |
| Billowy Noise 2 and 3 | Four passes displace the evolving surface using flow and warped noise. A finer pass adds small billows and erosion. | [Billowy.cpp](Billowy.cpp), [Warp.hpp](Warp.hpp) |
| Second profile and clips | Restore interior density and split the wispy lower band from the body. | [Hero.cpp](Hero.cpp) |
| Wisps and composite | Backtrace the lower band, rejoin by maximum density, then sharpen using a blurred copy. | [HeroTransport.cpp](HeroTransport.cpp), [HeroFinish.cpp](HeroFinish.cpp) |

The native cache root is `~/Downloads/Cahokia-study/Billowy/native/<run>/Billowy`. Inspect `corrected-chain/chain` for particles and the first volume stages, then `hero/chain` for clips, wisps and `HERO_CLOUD.vdb`. The viewer uses the positive part of the signed final density. The original file stays intact.

[Metal node acceleration](BUILD.md#metal-node-acceleration) is opt-in for new generations. It covers the noise, surface gradients, displacement and density sampling of both billow nodes and the velocity and six advection passes of the wisp node. The CPU implementation remains available for comparison.

## Renderer

[HeroVolume.cpp](HeroVolume.cpp) places stages in one 864 × 540 × 544 frame. [Renderer.mm](Renderer.mm) manages the Metal textures, pipelines and per-frame buffers. The preview in [Lighting.metal](Lighting.metal) marches optical depth with four approximate scattering orders and sky visibility probes. The tracer in [Scatter.metal](Scatter.metal) follows multiple scattering events and samples sunlight at each collision. Sparse native volumes default to eight explicit bounces followed by [interior diffusion](renderer-notes.md#interior-diffusion-for-the-sparse-viewer). Exposed paths keep tracing. Set `CAHOKIA_SAMPLING=classic` to trace throughout. Dense volumes use classic by default. Spatial guiding learns a directional distribution from the first batches of each render. See [sampling modes](renderer-notes.md#path-sampling).

## Animate a cloud

Click **Animate…** above the preview, choose a length and quality, and save an MP4. The movie evolves the current HERO_CLOUD with the RF01 cloud solver and uses the viewer's camera, sun, exposure and renderer. Set those first. **Cancel** stops it, and Finder shows the file when it is done.

* Each frame is one second of cloud motion, played at 15 frames per second. The limit is 60 seconds because the replaced detail looks worse after that.
* **Fast preview** takes about 4 seconds a frame on an M2 and **Path trace 64 spp** about 8.5, so the longest movies take about 5 and 9 minutes. Bright clouds stay grainy at 64 samples.
* To hold detail on the sunlit side, lower the exposure or raise **Filmic highlights** first.
* The solver settings were tuned on the edited seed 999 cloud.

[Animate.mm](Animate.mm) copies the density out of the GPU and starts `tower96`, bundled in the app from [tower.mm](../../scenes/rf01/tower.mm). The solver runs on 16 m cells while the density keeps its full resolution. It hands each frame back as 8³ blocks, which load into the same sparse atlas as the graph stages. The command line uses the default camera: `Cahokia animate RUN_FOLDER MOVIE.mp4 [seconds] [samples]`.

## Animation studies

| Experiment | Motion | How to view |
|---|---|---|
| Disney assembly | Two rising pulses deform eleven assembled VDB pieces. | ⌘1, enable **Crown flow** and scrub 0–144. Requires the Disney half VDB. |
| Native shoulder | The right shoulder swells and turns outward. Three smaller lobes move at different times. The left crown stalls. | Run the `shoulder` command on the edited seed 999 preset. |
| Growing billows | Three scales of rounded displacement build up along the moving rim. | Add `--buds` and [encode both comparisons](BUILD.md#animate-the-shoulder). |

The native shots are headless experiments. [Motion.metal](Motion.metal) traces each frame back to the finished 3D cloud and samples that volume once. The existing detail follows the motion without accumulating interpolation blur. The extra billows push the same surface outward on a staggered schedule. They improve the rim, but some stretching remains below the crest. The motion guides are specific to this edited cloud. Neither shot runs the atmospheric solver. **Animate…** does.

## Path tracing

Enable **Path trace** for a shaded native volume or in the ⌘3 window. Select 8–1,024 samples per pixel. The 512 × 320 image refines progressively. Moving the camera or changing nodes restarts the trace. Unchecking cancels it. Use **Compare → Same node · Preview** to keep the fast renderer on the right with linked orbit, pan and zoom. The control applies to the left pane only.

Click the **sun icon** beside the sample count for ±4 EV exposure and filmic highlight compression. Filmic rolls off brightness above middle gray. Both work on the latest linear image, including partially completed traces, without restarting sampling. Linked volume views share these settings. Reset display restores the original response. Slices and pre-rendered references stay unchanged.

The graph traces multiply scattered sunlight with the current orthographic camera. It retains the preview’s sky fill, backdrop, haze and exposure. The [offline studio comparison](BUILD.md#native-hero_cloud-in-the-same-disney-camera) uses Disney’s perspective camera and traces the sky and ground as well.

## Generate a cloud

Cahokia starts in **Native** mode with seed 42 and remembers the last successful seed. Enter an integer from 0 to 4294967295 and press Return or click **Generate**. The three input steps prepare seeded tables, shape and Mountain points. **Cancel** stops generation after the active stage returns. Selecting a volume runs the required Metal passes on the serial render queue. The first full cloud takes longer than a cached node switch.

### Edit shape and terrain

In **Native**, select **cloudshapegenerate1** or **mountain1**, then **Parameters**. Hover over a field for its range. Use **Regenerate** or Return to apply pending edits from both nodes. **Node defaults** resets just the selected form. **Show HERO_CLOUD** selects the final volume. Point previews use a fixed view. Returning to a volume restores the existing camera and comparison layout.

* Cloud Shape Generate controls guide length, width and distortion, radius seed, scatter offset, lift, minimum and maximum radius and 1–6 generations.
* Mountain controls element size, amplitude, roughness, lacunarity, octaves and raw noise. Set Noise seed to −1 to follow the main seed or choose a separate unsigned seed. Raw 1 skips the distribution remap.
* The main seed still controls billows, lower cuts, fog and wisps. With unchanged shape settings the app copies the current generation’s sphere file and starts processing geometry at Mountain. Otherwise it regenerates the guides first. Select **Show HERO_CLOUD** to evaluate the rest of the volume chain.

Select **Houdini tables** to inspect the saved native chain made with the calibrated tables. Switch back to **Native** to see the last generated version in the same view. In **Compare**, use the menu above the right pane to choose a reference.

* **Houdini VDB** loads the matching frame-one capture from the HIP.
* **Native · Houdini tables** uses the native pipeline with calibrated noise.
* **Disney VDB** keeps the separately framed Disney still on the right.
* **Previous · Seed 42** loads the earlier seeded cloud built from the captured base. Launch with `--compare-previous` to open this pair.

All except Disney link orbit, pan, zoom, reset, slice and stage selection. Drag either shaded volume to move both cameras. **Hide graph** gives the pair more space. After [full recovery](BUILD.md#recover-a-deleted-downloads-folder), open directly to seed 42 and the Houdini capture with

```sh
open -n /var/tmp/cahokia-recovery/Cahokia-study/native/Cahokia.app --args --compare-houdini
```

The default graph keeps one active recipe in GPU memory. Its two panes can share the same snapshot.
Point edits are saved under `~/Downloads/Cahokia-study/Billowy/sparse/<run>`. A run is named by its seed, with `-1`, `-2` and so on for edited versions.
Its `settings.json` holds the parameters. Regenerating with the same settings reuses the run. Existing native runs
supply points and tables directly. Intermediate display snapshots use 16-bit floats. HERO_CLOUD
and the working density use 32-bit floats. Signed fog is clamped for display only. **Attributes**
reports the atlas format, occupied blocks and cache status. Selecting a new recipe's volume, closing
the graph or memory pressure releases the stage cache. Bound images can stay active across a purge.
For persistent VDB stages launch with `CAHOKIA_NODES=metal` (hybrid) or `CAHOKIA_NODES=cpu`.
See [build instructions](BUILD.md#sparse-metal-preview).

## Basic Billowy network

Cahokia opens the network by default. Use ⌘N to return to it, ⌘1 for the Disney assembly editor or ⌘2 for the earlier Basic HIP comparison. The network reads Billowy.json bundled at build time. The repository already includes that JSON. The intermediate basic_billowy_cloud.txt is generated from ~/Downloads/basic_billowy_cloud.hip by ../hip_inventory.py. To verify the graph without overwriting the tracked file, run `sh ~/dev/cauliflower/Cahokia-study/restore.sh --inventory`. See [recovery options](BUILD.md#recover-a-deleted-downloads-folder) for deleted point and volume data. The inventory records the saved top-level inputs and parameters. No HIP is cooked when opening the viewer.

* The graph opens on HERO_CLOUD. Data flows from top to bottom, with the main chain in the middle, the mask that feeds the wispy noise on the left and side outputs on the right. [build_network.py](build_network.py) derives each row from the links. Click a node to change the procedural preview. Compare keeps the selected reference on the right. The layout, inspector tab and procedural camera survive node changes. In the shaded preview drag to orbit, Shift-drag or right-drag to pan, and scroll or pinch to zoom. Reset (⌘0) restores the camera. Fit resets only the graph.
* All Basic Billowy volumes share one world-space frame and Metal lighting. Slice shows the fixed central XY section and preserves the shaded camera. On cloudclip2, Base and Body select the two output ports. Point nodes show particle previews and P and pscale values.
* The viewer reads saved outputs. Reload refreshes the active seed and optional reference files. See [BUILD.md](BUILD.md) for the corrected chain and hero exports. Changes to upstream files do not automatically cook downstream nodes.
* Native mode computes both cloudclip5 and the vdbfrompolygons2 signed distance field. The latter appears as a solid interior. Teal nodes show the stage density or points. Stages that change storage or activate empty voxels share the corresponding density file. Attributes describe the displayed file. Gray nodes show labeled input density or settings only. The lighting networks have no volume output.
* The Disney reference uses ~/Downloads/wdas_cloud/wdas_cloud_half.vdb. Cloud data © 2017 Disney Enterprises, Inc., [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). Preview renders use a rotated and fitted view. The Disney preview loads on demand. The procedural preview reuses one Metal volume texture and discards obsolete renders.
* For offscreen checks set CAHOKIA_NETWORK_TEST to an existing output directory and run the built Cahokia.app/Contents/MacOS/Cahokia binary. It checks node selection, split layouts, clip outputs and camera changes. Compare moved.png with returned.png and front.png with reset.png using cmp.

For the `shape-generate` command and headless multi-seed comparison see [Cloud Shape Generate](Shape.md).

## Other windows

* **⌘3** opens the selected version of HERO_CLOUD in its own window.
  It shares the graph’s Metal renderer and camera controls.
* **⌘2** opens the [three-stage comparison](Basic.md) for the particle source.
* **⌘1** opens the eleven-piece Disney assembly editor described below.

## Disney assembly editor

* Click a piece to inspect it. Select **Pin output** to keep the combined cloud visible while editing. A dot toggles its input. Drag to pan, scroll or pinch to zoom, and click Fit to recenter.
* Enter numbers in the inspector and press Return. Placement uses world units and degrees. U, V and W refer to the source in Disney coordinates (−Z, Y, X). The mask slider is global.
* **Shaded** uses the Cahokia lighting. **Slice** shows density at the depth slider. **Mask** shows the cut weight inside occupied voxels at that depth. Disney VDB previews the source scaled to fit.
* **Crown flow** enables Experiment 1. Scrub 0–144 on the flow or output node. The enabled flow adds headroom. **Full quality** uses the original grid. PNG exports the currently displayed mode and resolution.
* Open and Save operate on versioned JSON recipes. The typed links are fixed to this assembly. Reset restores the bundled recipe. This is a viewer and parameter editor. It does not import HIP files or support rewiring.

### Assembly memory

Draft mode retains a least-recently-used cache of cropped scanline spans with a 192 MiB payload budget. After merging a new piece, eviction removes the oldest entries until measured residency is under budget. One in-flight piece can temporarily exceed it. Full quality clears this cache and merges directly into a single CPU grid. Changing frames or slice depth reuses the uploaded grid. The UI coalesces requests on a serial worker and drops stale results. A running frame can finish before the next starts.

The Metal number includes the renderer's live texture and pixel allocations. Neither counter includes OpenVDB, CPU scratch, framework overhead or the displayed image. Full animation requires several GiB overall. Release memory drops the volume, renderer and cache after in-flight work finishes. A system memory pressure notification also requests release. The next selection reloads the source.

Run `sh Cahokia-study/native/smoke.sh` from the repo root for the offscreen app test, using the default build directory and reference still. It exercises the views and JSON round trip and checks the full-quality PNG against the study.
