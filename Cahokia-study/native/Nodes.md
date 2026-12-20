# Basic Billowy node map

[Viewer](README.md) · [Build and capture](BUILD.md) · [HIP inventory](../Houdini.md)

The graph displays frame-one results. [SeedRun.mm](SeedRun.mm) launches the bundled native tools when Generate requests an uncached seed. [Network.mm](Network.mm) maps node names to files and handles selection. [Billowy.json](Billowy.json) records wiring and parameters. Selecting a node reads its saved data without cooking the graph.

## Point source and handoff

A point file has four floating-point columns per line, X, Y, Z and radius in scene units. Y is up. A density VDB contains an OpenVDB FloatGrid named `density` at 0.05 scene units per voxel. A signed distance field (SDF) stores distance to a surface, negative inside.

| Node | Input → output | Computation |
|---|---|---|
| cloudshapegenerate1 | Settings and sampler → shape3.points | [Grow](ShapeGeometry.hpp) secondary spheres from distorted guides. Fuse a copy and raise sphere bottoms to the floor. |
| mountain1 | shape3.points → mountain.points | [Displace](Mountain.cpp) X and Z with vector noise. Preserve order, height and radius. |
| vdbfromparticles1 | mountain.points → density.vdb | [Rasterize](Fog.cpp) spheres into a narrow SDF band and convert to fog. |
| cloudclip5 | Houdini particle fog → captured cloudclip5.vdb | Read the clipped Houdini reference. This first clip has no native evaluator. |

The graph takes the first three files from the latest passing lift 1.0 run under `Shape/runs`. [ShapeProbe.cpp](ShapeProbe.cpp) replays sampled streams. The independent [shape_run](Shape.md) uses [ShapeNative.hpp](ShapeNative.hpp) instead. The separate [Basic HIP comparison](Basic.md) uses [Shapes.cpp](Shapes.cpp).

**The native raster does not feed the corrected chain.** Starting with `Billowy/reference/cloudclip5.vdb`, each subsequent native stage consumes its predecessor’s result. The Houdini comparison files stay separate.

## What requires Houdini data?

| Path | Computed locally | Data needed from Houdini |
|---|---|---|
| Independent shape_run | Guides, scatter, noise and sphere radii | None |
| Graph point replay | Growth and reduction | Cached streams and responses for the sampled settings |
| Mountain | 3D noise, terrain and XZ displacement | Permutations, gradients and distribution curves |
| Corrected Billowy and wisps | 4D noise and derivatives, flow, fog and transport | Reusable noise tables and the starting clipped VDB |
| Viewer | Upload, camera and Metal rendering | Saved files only, including two reference grids |

The tables contain reusable noise coefficients. They do not store a cloud-shaped field. Sampling new positions or changing the noise scale uses the same coefficients. Changing replay settings can require new samples. The uncalibrated Billowy fallbacks are separate approximations. See [BUILD.md](BUILD.md) for the selection variables.

## Seeded default

[SeedNoise.cpp](SeedNoise.cpp) generates the same table layouts using seeded permutations and uniform gradient components. The flow table uses overlapping triples of vectors. Mountain’s input distribution is measured on the generated raw terrain and the desired distribution is uniform. The generator reads no external noise tables.

[seeded_chain.py](seeded_chain.py) starts at the current profile1 volume, holding the particle layout and first density profile fixed. Both Billowy stages, the cuts, fog and wisps use generated coefficients. The earlier Mountain displacement and its histogram remap are outside this comparison. See [BUILD.md](BUILD.md) for commands.

## Building the lobes

The paths below describe the calibrated version. For a generated seed, replace the leading Billowy directory with `Billowy/seeded/<seed>/Billowy` from billowy2 onward. The shared profile1 stays in its original location.

Each row reads scalar density and writes a new density grid on the same transform under `Billowy/corrected-chain/chain`.

| Node | Input → output VDB stem | Computation |
|---|---|---|
| cloudadjustdensityprofile1 | cloudclip5 → profile1 | [Rebuild](DensityProfile.cpp) the 0.1 contour and blend from 0.5 inside to 1 at the rim. |
| cloudbillowynoise2 | profile1 → billowy2 | [Displace](Billowy.cpp) along surface normals in four passes. Recompute the surface and carry a local weight between passes. |
| cloudbillowynoise3 | billowy2 → billowy3 | Add finer detail in one pass using warped noise and approximate cellular erosion. |
| cloudadjustdensityprofile3 | billowy3 → profile3 | Restore the 0.5 interior while retaining the displaced outer fog. |

[Flow.hpp](Flow.hpp) offsets the coarse pass’s sampling coordinates. [Warp.hpp](Warp.hpp) accumulates eight octaves of [4D noise](XNoise4.hpp) and bends the next sample with the gradient. [BillowyNoise.hpp](BillowyNoise.hpp) converts the noise to a scalar offset. The fine pass skips flow. The calibrated tables are reusable across positions and come from the local Houdini installation.

## Splitting and rejoining the cloud

[Hero.cpp](Hero.cpp), [HeroTransport.cpp](HeroTransport.cpp) and [HeroFinish.cpp](HeroFinish.cpp) write the following density grids under `Billowy/hero/chain`. File stems match node names except for the second clip output.

| Stage | Input → output | Computation |
|---|---|---|
| cloudclip1 | profile3 → cloudclip1 | Remove fog below a noisy height for each XZ column. |
| cloudclip2 | cloudclip1 → cloudclip2 and body | A second height divides the lower band (port 0) from the retained body (port 1). The body bypasses the wisp stages. |
| vdbactivate4 and volumenoisefog1 | lower band → volumenoisefog1 | Use spare grid bounds for transport. Blend folded noise into the lower fog with a vertical mask. |
| blast1, convertvdb6 and vdbfrompolygons2 | cloudclip1 → mesh → temporary SDF | Extract the 0.001 contour. Exterior distance weights the horizontal wind. The viewer shows the mesh input and a separately captured Houdini SDF for inspection. |
| cloudwispynoise1 | modulated fog, mask and SDF → cloudwispynoise1 | Backtrace six times through a fixed vector field. Sample density by trilinear interpolation. |
| volumewrangle2 | wisps → volumewrangle2 | Double the transported density. |
| vdbcombine4 | doubled wisps and body → vdbcombine4 | Take the nonnegative voxelwise maximum. volumeslice4 displays its middle XY section. |
| blast2 and convertvdb1 | merged fog → dense float array | Select density and pad the filter region. |
| volumeblur, convertvdb2 and HERO_CLOUD | dense array → HERO_CLOUD.vdb | Subtract a four-pass box blur from twice the merged density. Save the signed result as sparse fog. |

The viewer reuses density files across storage-only changes. The ambient occlusion nodes `volumeambientocclusion1` and `HERO_CLOUD_AMBIEND_OCCLUSION` show input density because there is no saved occlusion grid. The cloud_multiscatter and cloud_occlusion lighting networks expose settings only.

[HeroVolume.cpp](HeroVolume.cpp) puts each stage in a common 864 × 540 × 544 frame. It uses only positive density for extinction. The original signed files remain intact. Reference comparisons use the sum of voxelwise minima divided by the sum of maxima after world alignment and positive clipping. The frame-one comparison measured 89.65% overlap for wisps and 83.74% for HERO_CLOUD. See `Billowy/hero/metrics.csv` for all eight stages.
