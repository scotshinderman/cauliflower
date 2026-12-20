# Cahokia graph viewer

See [build and first-pass commands](BUILD.md). Generated images and intermediate data live in ~/Downloads/Cahokia-study.

Build the Cahokia target after configuring as described in [renderer notes](renderer-notes.md). Launch the resulting Cahokia.app in Cahokia-study/native under the build directory. This build uses the Homebrew OpenVDB libraries on this Mac and reads ~/Downloads/wdas_cloud/wdas_cloud_half.vdb. Shaders and the eleven-piece assembly are bundled.

* Click a piece to inspect it. Select **Pin output** to keep the combined cloud visible while editing. A dot toggles its input. Drag to pan, scroll or pinch to zoom, and click Fit to recenter.
* Enter numbers in the inspector and press Return. Placement uses world units and degrees. U, V and W refer to the source in Disney coordinates (−Z, Y, X). The mask slider is global.
* **Shaded** uses the Cahokia lighting. **Slice** shows density at the depth slider. **Mask** shows the cut weight inside occupied voxels at that depth. Disney VDB previews the source scaled to fit.
* **Crown flow** enables Experiment 1. Scrub 0–144 on the flow or output node. The enabled flow adds headroom. **Full quality** uses the original grid. PNG exports the currently displayed mode and resolution.
* Open and Save operate on versioned JSON recipes. The typed links are fixed to this assembly. Reset restores the bundled recipe. This is a viewer and parameter editor. It does not import HIP files or support rewiring.

## Memory

Draft mode retains a least-recently-used cache of cropped scanline spans with a 192 MiB payload budget. After merging a new piece, eviction removes the oldest entries until measured residency is under budget. One in-flight piece can temporarily exceed it. Full quality clears this cache and merges directly into a single CPU grid. Changing frames or slice depth reuses the uploaded grid. The UI coalesces requests on a serial worker and drops stale results. A running frame can finish before the next starts.

The Metal number includes the renderer's live texture and pixel allocations. Neither counter includes OpenVDB, CPU scratch, framework overhead or the displayed image. Full animation requires several GiB overall. Release memory drops the volume, renderer and cache after in-flight work finishes. A system memory pressure notification also requests release. The next selection reloads the source.

Run `sh Cahokia-study/native/smoke.sh` from the repo root for the offscreen app test, using the default build directory and reference still. It exercises the views and JSON round trip and checks the full-quality PNG against the study.

Open **Basic HIP…** for the [three-stage Houdini comparison](Basic.md).

See [Headless Mountain](Mountain.md) for the calibrated evaluator, JSON Lines and optional VDB outputs.

## Basic Billowy network

Cahokia opens the network by default. Use ⌘N to return to it, ⌘1 for the Disney assembly editor or ⌘2 for the earlier Basic HIP comparison. The network reads Billowy.json bundled at build time. To regenerate that inventory, run `python3 build_network.py ~/Downloads/Cahokia-study/basic_billowy_cloud.txt > Billowy.json` in this directory. The inventory records the saved top-level inputs and parameters. No HIP is cooked when opening the viewer.

* Click either of the first two nodes to see depth-tested particles and their ordered P and pscale values. Choose VDB from Particles or the separate Disney reference tile for grid attributes. Gray nodes expose saved parameters and input connections only. Their comparison stays pinned to the two rendered sources.
* Compare, Procedural and Disney use the existing Metal renderer with identical lighting, exposure and march spacing. Each active bounding box is independently scaled to fit. Slice shows the middle depth. Hide graph enlarges the preview. Drag to pan, scroll to zoom and use Fit to reset.
* Reload picks the latest passing lift 1.0 Shape run with a density VDB. To generate another run use `python3 shape_replay.py --vdb` after building shape_probe and mountain_run. This diagnostic replay reuses sampled Houdini noise and random streams. New queries require `python3 shape_replay.py --refresh --vdb` with hython installed. The viewer does not evaluate the remaining HIP stages.
* The Disney reference uses ~/Downloads/wdas_cloud/wdas_cloud_half.vdb. Cloud data © 2017 Disney Enterprises, Inc., [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). Preview renders use a rotated and fitted view. The worker processes one volume at a time, then releases the VDB and Metal textures and retains images and table data.
* For offscreen checks set CAHOKIA_NETWORK_TEST to an existing output directory and run the built Cahokia.app/Contents/MacOS/Cahokia binary. It exercises node selection and output views, writing network.png, points.png, procedural.png and disney.png.

For the standalone generator and headless multi-seed comparison see [Cloud Shape Generate](Shape.md).
