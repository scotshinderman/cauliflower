# Cut surface control

This archived mask applies to the Disney assembly. Open ~/Downloads/Cahokia-study/masks.html locally and drag across the render. The left portion shows the original and the right shows either 50% or 100% masking. The slider reveals precomputed images. masks.png is the full-strength comparison.

Run `sh mask.sh 0.65` to generate custom.png at another strength from 0 to 1. `sh run.sh` still uses the original smooth cuts. Zero strength reproduced the previous render.png byte for byte.

The optional fifth argument to study controls how far the feather boundary can move. The ellipsoid and source density supply a continuous mask. Four octaves of folded simplex noise offset the boundary where the crop cuts through dense material. The pass can expose previously cropped voxels as well as trim them. The field is evaluated per piece in translated coordinates. No changes to the Disney sample positions, assembly file, grid spacing, camera or lighting. This borrows selective masking from the SideFX graph. It does not reproduce the Houdini mask SDF or four SOP passes.

The top-level inventories in Houdini.md cover 80 nodes in Billowy Cloud Generator and 28 in Basic. Walking upstream from CLOUD_RENDER reaches 72 including 4 bypassed nodes and all switch inputs. HERO_CLOUD reaches 23 in Basic. These are wiring counts, not cook counts. No Houdini runtime is involved in rendering this study.
