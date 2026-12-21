# Cahokia graph viewer

[Build and run](BUILD.md) · [Node inputs and outputs](Nodes.md) · [Metal renderer](renderer-notes.md)

## Path tracing

Enable **Path trace** below a shaded native volume or in the ⌘3 window. Select 8–1,024 samples per pixel. The 512 × 320 image refines progressively. Moving the camera or changing nodes restarts the trace. Unchecking cancels it. Use **Compare → Same node · Preview** to keep the fast renderer on the right with linked orbit, pan and zoom. The control applies to the left pane only.

Click the **sun icon** beside the sample count for ±4 EV exposure and filmic highlight compression. Both work on the latest linear image, including partially completed traces, without restarting sampling. Linked volume views share these settings. Reset display restores the original response. Slices and pre-rendered references stay unchanged.

The graph traces multiply scattered sunlight with the current orthographic camera. It retains the preview’s sky fill, backdrop, haze and exposure. The [offline studio comparison](BUILD.md#native-hero_cloud-in-the-same-disney-camera) uses Disney’s perspective camera and traces the sky and ground as well.

## Generate a cloud

Cahokia starts in **Native** mode with seed 42 and remembers the last successful seed. Enter an integer from 0 to 4294967295 and press Return or click **Generate**. A new seed takes about two minutes on the development Mac. The current preview remains interactive during the eleven stages. **Cancel** discards the unfinished run.

### Edit shape and terrain

In **Native**, select **cloudshapegenerate1** or **mountain1**, then **Parameters**. Hover over a field for its range. Use **Regenerate** or Return to apply pending edits from both nodes. **Node defaults** resets just the selected form. **Show HERO_CLOUD** selects the final volume. Point previews use a fixed view. Returning to a volume restores the existing camera and comparison layout.

* Cloud Shape Generate controls guide length, width and distortion, radius seed, scatter offset, lift, minimum and maximum radius and 1–6 generations.
* Mountain controls element size, amplitude, roughness, lacunarity, octaves and raw noise. Set Noise seed to −1 to follow the main seed or choose a separate unsigned seed. Raw 1 skips the distribution remap.
* The main seed still controls billows, lower cuts, fog and wisps. With unchanged shape settings the app copies the current generation’s sphere file and starts processing geometry at Mountain. Otherwise it regenerates the guides first. Both paths continue through HERO_CLOUD.

Select **Houdini tables** to inspect the saved native chain made with the calibrated tables. Switch back to **Native** to see the last generated version in the same view. In **Compare**, use the menu above the right pane to choose a reference.

* **Houdini VDB** loads the matching frame-one capture from the HIP.
* **Native · Houdini tables** uses the native pipeline with calibrated noise.
* **Disney VDB** keeps the separately framed Disney still on the right.

* **Previous · Seed 42** loads the earlier seeded cloud built from the captured base. Launch with `--compare-previous` to open this pair.

All except Disney link orbit, pan, zoom, reset, slice and stage selection. Drag either shaded volume to move both cameras. **Hide graph** gives the pair more space. After [full recovery](BUILD.md#recover-a-deleted-downloads-folder), open directly to seed 42 and the Houdini capture with

```sh
open -n /var/tmp/cahokia-recovery/Cahokia-study/native/Cahokia.app --args --compare-houdini
```

The default cloud uses roughly 0.8 GiB under `~/Downloads/Cahokia-study/Billowy/native/<seed>`. Edited variants append the parameter values to the directory name. Matching seed and settings load the cached VDBs. Large dimensions and radii can increase memory and disk use substantially. The cache is persistent and has no automatic eviction. Each active volume pane retains one Metal density texture. Leaving Compare releases the reference texture.

## Basic Billowy network

Cahokia opens the network by default. Use ⌘N to return to it, ⌘1 for the Disney assembly editor or ⌘2 for the earlier Basic HIP comparison. The network reads Billowy.json bundled at build time. The repository already includes that JSON. The intermediate basic_billowy_cloud.txt is generated from ~/Downloads/basic_billowy_cloud.hip by ../hip_inventory.py. To verify the graph without overwriting the tracked file, run `sh ~/dev/cauliflower/Cahokia-study/restore.sh --inventory`. See [recovery options](BUILD.md#recover-a-deleted-downloads-folder) for deleted point and volume data. The inventory records the saved top-level inputs and parameters. No HIP is cooked when opening the viewer.

* The graph opens on HERO_CLOUD. Click a node to change the procedural preview. Compare keeps the selected reference on the right. The layout, inspector tab and procedural camera survive node changes. In the shaded preview drag to orbit, Shift-drag or right-drag to pan, and scroll or pinch to zoom. Reset (⌘0) restores the camera. Fit resets only the graph.
* All Basic Billowy volumes share one world-space frame and Metal lighting. Slice shows the fixed central XY section and preserves the shaded camera. On cloudclip2, Base and Body select the two output ports. Point nodes show particle previews and P and pscale values.
* The viewer reads saved outputs. Reload refreshes the active seed and optional reference files. See [BUILD.md](BUILD.md) for the corrected chain and hero exports. Changes to upstream files do not automatically cook downstream nodes.
* Native mode computes both cloudclip5 and the vdbfrompolygons2 signed distance field. The latter appears as a solid interior. Teal nodes show the stage density or points. Stages that change storage or activate empty voxels share the corresponding density file. Attributes describe the displayed file. Gray nodes show labeled input density or settings only. The lighting networks have no volume output.
* The Disney reference uses ~/Downloads/wdas_cloud/wdas_cloud_half.vdb. Cloud data © 2017 Disney Enterprises, Inc., [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). Preview renders use a rotated and fitted view. The Disney preview loads on demand. The procedural preview reuses one Metal volume texture and discards obsolete renders.
* For offscreen checks set CAHOKIA_NETWORK_TEST to an existing output directory and run the built Cahokia.app/Contents/MacOS/Cahokia binary. It checks node selection, split layouts, clip outputs and camera changes. Compare moved.png with returned.png and front.png with reset.png using cmp.

For the standalone generator and headless multi-seed comparison see [Cloud Shape Generate](Shape.md).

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
