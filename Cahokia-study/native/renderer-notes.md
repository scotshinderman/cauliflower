# Cahokia renderer

The native targets use the lighting of the Downloads study and the deformation of Experiment 1. The original preview and RF01/BOMEX targets are separate. Configure the project with `cmake -S . -B /var/tmp/cahokia-native -DCAHOKIA=ON -DCMAKE_BUILD_TYPE=Release`. The default is on when the project has found OpenVDB.

## Basic Billowy preview

[HeroVolume.cpp](HeroVolume.cpp) aligns all node volumes by their world origin on a fixed 864 × 540 × 544 grid. Its 0.48 renderer spacing is distinct from the 0.05 scene-unit VDB spacing. A change of node replaces the uploaded density while keeping the camera. The front and orbit kernels share the same lighting. Orbit rotates the rays with a fixed world-space sun. Reset uses the fixed front kernel for reproducible pixel values.

The viewer renders a draft during camera changes and refines it at rest. The central XY slice is independent of camera rotation. The [node map](Nodes.md) describes which grids supply each preview.

## Disney assembly render and test

From the repository root, after configuration and with the study in Downloads, run

```sh
b=/var/tmp/cahokia-native
cmake --build "$b" --target cahokia_render cahokia_tests -j4
bin="$b/Cahokia-study/native"
v="$HOME/Downloads/wdas_cloud/wdas_cloud_half.vdb"
o="$HOME/Downloads/Cahokia-study/Viewer"
mkdir -p "$o"
"$bin/cahokia_tests" "$v"
"$bin/cahokia_render" "$v" "$o/partial" .5 0 72 144
"$bin/cahokia_render" "$v" "$o/check" 0
"$bin/cahokia_render" "$v" "$o/masked" 1
python3 Cahokia-study/native/compare.py "$o"
```

The last command uses ffmpeg to decode the original reference PNGs and PPMs. For float comparisons add `--linear DIR` with the original check.pfm, partial.pfm and masked.pfm. The CLI writes linear RGB PFM and display RGB PPM. Filenames take a prefix, then the mask strength, then any requested Experiment 1 frames. Static output is always included.

## Disney assembly data flow

Recipe.cpp imports the existing placements. Assembly.cpp verifies the grid transform and samples the OpenVDB density with an accessor per task. Mask.hpp defines the folded simplex field. The maximum operation joins overlapping densities without doubling extinction. Negative X scale mirrors the spire. Guide mode displays the feather weight wherever the source has density.

Renderer.mm owns the Metal device, queue, pipelines, reusable output buffer and 3D textures. Lighting.metal integrates extinction and approximates multiple scattering using four orders plus fill from three directions. Compile-time specialization preserves the sky arithmetic of each original. Motion.metal optionally traces back through the Experiment 1 velocity field and samples the unwarped grid once. Image.cpp owns display encoding and file formats.

The assembly camera is orthographic. Full assembly resolution uses 800 × 500 × 719 R32F samples at 0.48 spacing. Animation adds 125 rows of sky above the cloud. Draft uses twice the spacing and rounds grid extents up. Its march steps and sampling differ, so compare references in full quality.

This study uses the [Disney cloud](https://www.disneyanimation.com/resources/clouds/) © 2017 Disney Enterprises, Inc., [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). Derived renders crop, transform, combine, optionally deform and relight that volume under the same license.

### Path sampling

The viewer and disney_transport share Scatter.metal. The preview march is unchanged. Set CAHOKIA_SAMPLING in the launch environment to compare these modes.

| Value | Continuation | Sun visibility |
|---|---|---|
| classic | HG | binary delta tracking |
| guide | sun and HG mixture | binary delta tracking |
| ratio (default) | HG | ratio tracking |
| short | HG | ratio tracking for two candidates, then binary |
| both | sun and HG mixture | ratio tracking |

Free flights use an 8-voxel segment with a padded local density upper bound. For shadow candidates, ratio tracking multiplies visibility by one minus density divided by the bound. Full ratio tracking uses unbiased roulette below 0.0001 pending contribution. The short option limits overhead on long paths.

The analytic guide tests four sunward points to estimate local optical depth at the first five interactions. Its mix fraction is 0.06 exp(-tau), disabled below 0.001. Both directional proposals use Henyey–Greenstein with g = 0.877. The throughput correction is the physical phase function divided by the full mixture PDF. The direct sun sample uses the incoming weight. This guide has no training pass or persistent cache.

On seed 999 at 64 spp in the studio camera, fractional shadows lowered equal-sample error but took more time. Compare equal-time results before choosing a mode for a sequence.
