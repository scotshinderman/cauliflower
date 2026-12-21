# Basic Billowy comparison

Use **Basic HIP…** in Cahokia.app. The comparison window reads two arrays of sphere centers and radii and one fog grid from `~/Downloads/Cahokia-study/Basic`. It does not launch Houdini. The left panel uses frame 1 of the downloaded HIP cooked in Houdini Apprentice 22.0.508. The left and right sphere previews use the same depth-tested orthographic display. The two fog grids use the same Cahokia Metal lighting. The views show geometry and density differences, not a comparison of Karma with Metal.

**Native chain** passes each C++ result downstream. **Same input** gives the selected C++ operation the preceding Houdini capture. In that mode the upstream controls are disabled. Switch front/top to check depth. The diagnostic camera uses a fixed 40 × 25 world-unit window. Extreme settings can move particles outside that window. Changing controls affects only the native side.

This window uses the original two-guide scatter in Shapes.cpp. Its fitted seed
14677 was chosen on the same example used for comparison. Use seed 31 as an
unfitted alternative. For independent shape generation and validation across
seeds, see [Shape.md](Shape.md). The [graph](README.md) uses a separate
sample replay for its first three nodes.

[Mountain](Mountain.md) preserves point order, Y and radius. The comparison
window can fall back to approximate terrain if the local tables are missing.
VDB from Particles rasterizes spheres at 0.05 spacing and converts the signed
distance band to fog. Compare with **Same input** to isolate this conversion
from errors in earlier point positions.

## Reproduction

From the project root use the build described in [BUILD.md](BUILD.md). The capture reads the HIP and does not save edits. The last two positional arguments of capture.py are optional.

```sh
s=Cahokia-study/native
b=/var/tmp/cahokia-native
o="$HOME/Downloads/Cahokia-study/Basic"
h=/Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources/bin/hython
"$h" "$s/capture.py" "$o" "$HOME/Downloads/basic_billowy_cloud.hip"
cmake --build "$b" --target Cahokia -j3
mkdir -p "$o/check"
cli="$b/$s/Cahokia.app/Contents/MacOS/Cahokia"
"$cli" verify "$o" "$o/check"
"$cli" fit "$o"
CAHOKIA_BASIC_TEST="$o" "$b/$s/Cahokia.app/Contents/MacOS/Cahokia"
```

The check writes full linear/display pairs under Basic/check and tests the common-input fog against every voxel and rendered pixel. The offscreen UI check records steps 0–2 for the chain, 3–4 for common input and 5 for the alternate seed from above. The source is [SideFX's Billowy Cloud Generator](https://www.sidefx.com/contentlibrary/billowy-cloud-generator/). The reference captures are local to this study and are not bundled in the app.
