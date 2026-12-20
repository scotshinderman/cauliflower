# Basic Billowy comparison

Use **Basic HIP…** in Cahokia.app. The comparison window reads two arrays of sphere centers and radii and one fog grid from `~/Downloads/Cahokia-study/Basic`. It does not launch Houdini. The left panel uses frame 1 of the downloaded HIP cooked in Houdini Apprentice 22.0.508. The left and right sphere previews use the same depth-tested orthographic display. The two fog grids use the same Cahokia Metal lighting. The views show geometry and density differences, not a comparison of Karma with Metal.

**Native chain** passes each C++ result downstream. **Same input** gives the selected C++ operation the preceding Houdini capture. In that mode the upstream controls are disabled. Switch front/top to check depth. The diagnostic camera uses a fixed 40 × 25 world-unit window. Extreme settings can move particles outside that window. Changing controls affects only the native side.

The table below records the original comparison before the [headless Mountain update](Mountain.md). Rebuilding with local noise calibration enables the revised evaluator. The historical seed fit and full-chain score used the legacy evaluator.

| Stage | Original implementation and measured result |
|---|---|
| Cloud Shape Generate | Approximation for this mediocris preset. Two distorted guides, 24 sites each, three scatter samples per site, secondary scattering, spatial reduction and sphere floor constraints. The actual HDA produces 144 initial particles, 573 candidates and 407 final spheres. Our independent scatter produces 418 on the fitted setting. |
| Mountain | C++ approximation to the evaluated Attribute Noise X/Z mask, vector amplitude 3, size 7, simplex hybrid terrain, eight octaves, lacunarity 2.01234 and roughness 0.4. The noise basis and normalization differ. With the same 407 inputs the horizontal RMS error is 3.626 world units. Y and radii stay fixed. |
| VDB from Particles | OpenVDB sphere rasterization and SDF to fog conversion. Voxel width 0.05, three-voxel band, minimum radius 1.5 voxels, radius multiplier 1. Compared over the union of both index bounds with vacuum outside. Same input matches the captured densities exactly. The independent chain gives 49.168% overlap by sum(min) / sum(max). |

**Fitted 14677** selects a deterministic native scatter seed by searching 1–20,000, retaining counts within 42 of the reference and scoring projected silhouettes before and after Mountain plus count error. This uses the same example for fitting and evaluation. Seed 31 is available for an unfitted comparison. The native chain does not read reference particle positions to place its spheres. The two-guide curve, random sequence, reduction and terrain are independent approximations, not general implementations of all HDA parameters.

## Reproduction

From the project root use the build described in renderer-notes.md. The capture reads the HIP and does not save edits. The last two positional arguments of capture.py are optional.

```sh
s=Cahokia-study/native
b=/var/tmp/cahokia-native
o="$HOME/Downloads/Cahokia-study/Basic"
h=/Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources/bin/hython
"$h" "$s/capture.py" "$o" "$HOME/Downloads/basic_billowy_cloud.hip"
cmake --build "$b" --target Cahokia basic_check basic_fit -j3
mkdir -p "$b/check"
"$b/$s/basic_check" "$o" "$b/check"
"$b/$s/basic_fit" "$o"
CAHOKIA_BASIC_TEST="$o" "$b/$s/Cahokia.app/Contents/MacOS/Cahokia"
```

The check writes full linear/display pairs to the build directory and tests the common-input fog against every voxel and rendered pixel. The offscreen UI check records steps 0–2 for the chain, 3–4 for common input and 5 for the alternate seed from above. The source is [SideFX's Billowy Cloud Generator](https://www.sidefx.com/contentlibrary/billowy-cloud-generator/). The reference captures are local to this study and are not bundled in the app.
