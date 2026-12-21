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

### Seed 999 shoulder study

Build the headless `hero_shoulder` target. The input is the native seed 999 HERO_CLOUD from the default three-generation recipe. The animation is specific to that layout. From the repository root with the Xcode build directory in `b`, run

```sh
cmake --build "$b" --config Release --target hero_shoulder
key=999,1,2,0.25,1,30,0.75,1,2,3,7,3,0.9,2.01234,8,0,-1
hero="$HOME/Downloads/Cahokia-study/Billowy/native/$key/Billowy/hero/chain/HERO_CLOUD.vdb"
out="$HOME/Downloads/Cahokia-study/Shoulder-999"
"$b/Cahokia-study/native/Release/hero_shoulder" "$hero" "$out/frames" 96
ffmpeg -framerate 24 -i "$out/frames/%04d.ppm" -vf 'tpad=start_mode=clone:start=10:stop_mode=clone:stop=22' -c:v libx264 -crf 13 -pix_fmt yuv420p "$out/shoulder.mp4"
```

The final argument counts intervals. The first of 97 frames must match the static linear render exactly. Output uses the viewer preview, zero exposure offset and 75% filmic highlight compression.

The shoulderFlow kernel in Motion.metal uses four selected Mountain positions as guides. The right group expands and curls toward the camera, with staggered pulses for its three smaller lobes. The adjacent crown briefly lifts and stalls. Each frame traces a 3D coordinate field back to the original volume using 24 midpoint steps. The renderer samples the finished density once through that map. This carries both scales of billowy detail and the final sharpening along with the lobes. No graph recook occurs and the field cannot generate fresh surface detail. Large stretches can enlarge the original features.

#### Growing fine billows on the moving shoulder

Use the same seed 999 input and output directory as above. Keep the original frames for the control. Pillow and ffmpeg are needed for the labeled comparisons.

```sh
"$b/Cahokia-study/native/Release/hero_shoulder" "$hero" "$out/buds" 96 --buds
python3 Cahokia-study/native/shoulder_compare.py "$out"
```

The optional pass operates after the inverse shoulder motion and before sampling the original fog. It projects the rest direction from inside the shoulder onto a plane facing up and forward. Three staggered layers of rounded caps expand in that chart. Fine relief grows more strongly on the larger caps. Position and onset come from a stable site hash, so no frame changes the population. The first frame has zero added displacement. A radial remap pulls existing density outward while preserving the original angular ordering and rolling motion.

The maximum displacement in the chart is 1.18 scene units. Its inner fade extends over 2 units, so the maximum inward slope of the displacement is 0.885. This keeps the inverse radial map increasing. The remap preserves existing connections in the continuous field, although occlusion and voxel sampling can still hide or reveal features. It does not create separate cloud particles or model condensation.
