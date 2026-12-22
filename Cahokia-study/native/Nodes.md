# Basic Billowy node map

[Viewer](README.md) · [Build and capture](BUILD.md) · [HIP inventory](../Houdini.md)

The graph displays frame-one results. [SeedRun.mm](SeedRun.mm) dispatches each uncached generation stage directly through the shared native library; it does not spawn a process. Metal work within a stage is encoded as compute pipelines, while point generation and OpenVDB operations remain host-side. [Network.mm](Network.mm) maps graph selections to logical stage names. [Billowy.json](Billowy.json) records wiring and parameters.

In the graph viewer the native volume paths below identify GPU snapshots. Only the VDB backends write these files. [Sparse.mm](Sparse.mm) evaluates as far as the requested stage group and keeps compact snapshots for the active recipe. Rasterization and the base clip run together. The base split, wind, transport and composite share a pass group. Returning to a generated stage binds its existing atlas. The final sharpening step releases the construction buffers.

[Lighting.metal](Lighting.metal) and [Scatter.metal](Scatter.metal) use the same page table, voxel coordinates and filtered sampler. For path tracing the Metal kernels reduce each 8³ tile to its maximum density and bound the neighboring tiles for a flight of up to eight voxels. No dense density copy or CPU readback is needed. The VDB node descriptions below document the reference implementation. GPU distance reconstruction uses the iterative solver in [Sparse.metal](Sparse.metal).

## Point source and handoff

A point file has four floating-point columns per line, X, Y, Z and radius in scene units. Y is up. A density VDB contains an OpenVDB FloatGrid named `density` at 0.05 scene units per voxel. A signed distance field (SDF) stores distance to a surface, negative inside.

| Node | Input → output | Computation |
|---|---|---|
| cloudshapegenerate1 | Settings and sampler → shapeN.points | [Grow](ShapeGeometry.hpp) secondary spheres from distorted guides. Fuse a copy and raise sphere bottoms to the floor. |
| mountain1 | shapeN.points → mountain.points | [Displace](Mountain.cpp) X and Z with vector noise. Preserve order, height and radius. |
| vdbfromparticles1 | mountain.points → density.vdb | [Rasterize](Fog.cpp) spheres into a narrow SDF band and convert to fog. |
| cloudclip5 | density.vdb → clip5.vdb | [Clip](DensityProfile.cpp) the fog at world Y ≤ 0.4. On the preset grid, row 9 is the first retained row. |

The default path uses [ShapeNative.hpp](ShapeNative.hpp) for the editable guides. N is the selected generation count. Mountain uses either the main seed or a separate noise seed. A Mountain-only edit reuses the active shapeN.points. Each stage consumes its predecessor. All files above live in the seed’s corrected-chain/chain directory. The optional reference replay reads cached streams with [ShapeProbe.cpp](ShapeProbe.cpp). The earlier [Basic HIP comparison](Basic.md) uses [Shapes.cpp](Shapes.cpp).

## Seeded default

[SeedNoise.cpp](SeedNoise.cpp) generates the same table layouts using seeded permutations and uniform gradient components. The flow table uses overlapping triples of vectors. Mountain’s input distribution is measured on the generated raw terrain and the desired distribution is uniform. The generator reads no external noise tables.

[seeded_chain.py](seeded_chain.py) with `--native` runs the complete pipeline without captures. Omitting the flag reproduces the older comparison that starts with the shared profile1 volume. See [BUILD.md](BUILD.md) for commands.

## Density and billows

For native runs, replace the leading Billowy directory below with `Billowy/native/<run>/Billowy`. The previous comparison lives under `Billowy/seeded/<seed>/Billowy` from billowy2 onward.

Each row reads scalar density and writes a new density grid on the same transform under `Billowy/corrected-chain/chain`.

| Node | Input → output VDB stem | Computation |
|---|---|---|
| cloudadjustdensityprofile1 | cloudclip5 → profile1 | [Rebuild](DensityProfile.cpp) the 0.1 contour and blend from 0.5 inside to 1 at the rim. |
| cloudbillowynoise2 | profile1 → billowy2 | [Displace](Billowy.cpp) along surface normals in four passes. Recompute the surface and carry a local weight between passes. |
| cloudbillowynoise3 | billowy2 → billowy3 | Add finer detail in one pass using warped noise and approximate cellular erosion. |
| cloudadjustdensityprofile3 | billowy3 → profile3 | Restore the 0.5 interior while retaining the displaced outer fog. |

[Flow.hpp](Flow.hpp) offsets the coarse pass’s sampling coordinates. [Warp.hpp](Warp.hpp) accumulates eight octaves of [4D noise](XNoise4.hpp) and bends the next sample with the gradient. [BillowyNoise.hpp](BillowyNoise.hpp) converts the noise to a scalar offset. The fine pass skips flow. Native generation uses the seed tables above. Only the optional calibrated comparison uses tables exported from Houdini.

## Splitting and rejoining the cloud

[Hero.cpp](Hero.cpp), [HeroTransport.cpp](HeroTransport.cpp) and [HeroFinish.cpp](HeroFinish.cpp) write the following density grids under `Billowy/hero/chain`. File stems match node names except for the second clip output.

| Stage | Input → output | Computation |
|---|---|---|
| cloudclip1 | profile3 → cloudclip1 | Remove fog below a noisy height for each XZ column. |
| cloudclip2 | cloudclip1 → cloudclip2 and body | A second height divides the lower band (port 0) from the retained body (port 1). The body bypasses the wisp stages. |
| vdbactivate4 and volumenoisefog1 | lower band → volumenoisefog1 | Use spare grid bounds for transport. Blend folded noise into the lower fog with a vertical mask. |
| blast1, convertvdb6 and vdbfrompolygons2 | cloudclip1 → mesh → vdbfrompolygons2.vdb | Extract the 0.001 contour. Exterior distance weights the horizontal wind. The viewer shows the mesh input and the native SDF for inspection. |
| cloudwispynoise1 | modulated fog, mask and SDF → cloudwispynoise1 | Backtrace six times through a fixed vector field. Sample density by trilinear interpolation. |
| volumewrangle2 | wisps → volumewrangle2 | Double the transported density. |
| vdbcombine4 | doubled wisps and body → vdbcombine4 | Take the nonnegative voxelwise maximum. volumeslice4 displays its middle XY section. |
| blast2 and convertvdb1 | merged fog → dense float array | Select density and pad the filter region. |
| volumeblur, convertvdb2 and HERO_CLOUD | dense array → HERO_CLOUD.vdb | Subtract a four-pass box blur from twice the merged density. Save the signed result as sparse fog. |

The viewer reuses density files across storage-only changes. The ambient occlusion nodes `volumeambientocclusion1` and `HERO_CLOUD_AMBIEND_OCCLUSION` show input density because there is no saved occlusion grid. The cloud_multiscatter and cloud_occlusion lighting networks expose settings only.

[HeroVolume.cpp](HeroVolume.cpp) puts each stage in a common 864 × 540 × 544 frame. It uses only positive density for extinction. The original signed files remain intact. Reference comparisons use the sum of voxelwise minima divided by the sum of maxima after world alignment and positive clipping. The frame-one comparison measured 89.65% overlap for wisps and 83.74% for HERO_CLOUD. See `Billowy/hero/metrics.csv` for all eight stages.
