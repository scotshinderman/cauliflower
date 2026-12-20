# Proposed next steps

## 1. Preserve the renderer while cleaning it up

Use the parent study's partial.png, the 0% and 100% cuts and the three Experiment 1 keyframes as regression fixtures. First migrate the study's actual Metal lighting to the project. The older shaders/Renderer.metal preview uses different lighting. Avoid changing RF01 or BOMEX.

Separate the OpenVDB reader, density assembly, optional field deformation, Metal renderer and image writer. Give the renderer an explicit grid transform, camera, lighting and output size. Reuse its textures and pipelines. Document the coordinate conversion, voxel-center sampling, extinction scale and approximations in the scattering model. Keep a command-line path so the viewer and tests render through the same code.

Check linear radiances before tone mapping and compare the original same-size images on the same GPU. Verify an empty field, homogeneous slab, flipped axis and bounds. Treat unexpected image changes as regressions before touching lighting.

## 2. Build a small viewer around one working graph

Start with the familiar Cahokia result as a test graph. A VDB reader feeds eleven selection and transform nodes, then a maximum merge and the renderer. The deformation node is optional. The first viewer needs pan, zoom, node selection, bypass, a parameter inspector and an output preview. Selecting a node should show just its output in the fixed camera, with a toggle for a density slice or mask. Save recipes as versioned JSON with typed connections. Recompute only downstream nodes. Store crop parameters and bounds instead of allocating eleven full grids.

## 3. Reproduce one Houdini chain at a time

Use basic_billowy_cloud.hip first. Inspect the installed subnet internals and record evaluated settings and reference outputs at a small fixed grid and seed. Compare point counts and radius histograms for Cloud Shape Generate and Mountain. Compare bounds, slices and integrated density for rasterization, clipping, profiles, billowy passes and maximum merge. Render the reference and native volumes through the same Metal lighting to isolate differences. Distinguish direct matches from approximate replacements.

Then add the larger generator's guide curves, flattening, intersection guides, two replication stages, SDF mask branch and four masked billow passes in saved order 1 → 4 → 2 → 3. The current cut mask serves a different purpose. Keep it available as its own operation. See ../Houdini.md for the inspected wiring. Defer freeform wiring and general HIP import until selecting and comparing individual outputs works.
