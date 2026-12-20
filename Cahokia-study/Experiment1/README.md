# Experiment 1 · Crown rollover

This archived animation belongs to the Disney assembly. In ~/Downloads/Cahokia-study/Experiment1, watch crown.mp4 (1024 × 800, 24 fps). stages.png shows frames 0, 72 and 144. Run `sh ~/dev/cauliflower/Cahokia-study/Experiment1/run.sh` to rebuild, render and encode. It requires the same Homebrew libraries and Disney half-resolution VDB as the parent study. The script regenerates the frames and movie in ~/Downloads/Cahokia-study/Experiment1. Allow about 350 MiB for the PPM frames. The frame numbers represent animation time only.

## What moves

The C++ assembly uses all eleven selections and the 0.5 cut mask once. The original 800 × 500 × 719 density field stays on the GPU. In study.metal, velocity() prescribes a rising, widening core with a descending outer ring, two brief shoulder lifts, secondary pulses near the tip and a delayed roll in front. All pieces share this flow after the maximum-density merge. The bottom is anchored. There is no collision response, condensation or pressure solve. Occlusion and changing shadows can suggest lobes passing one another, but the model has no independent lobe identities after assembly.

The flow kernel integrates backwards in 16 midpoint steps. It stores displacement at four-cell intervals as half floats. The warp kernel interpolates that displacement and samples the original field once per output voxel. The cut masks move along with their source material. This avoids progressive blur from resampling the previous frame. Large deformations can still stretch detail and magnify smooth cut faces.

## What stays fixed

The renderer uses the same ray step, sun, sky fill, approximate scattering, exposure and pixel scale as the 50% still. There are 125 extra rows of voxels at the top, giving 160 extra image rows. The sky gradient uses the original height and holds its top color in the extra sky. To check registration, crop frame zero to 1024 × 640 at (0,160) and compare with ../partial.png before video compression.

## Credits

Derived from the [Walt Disney Animation Studios Cloud Data Set](https://www.disneyanimation.com/resources/clouds/), © 2017 Disney Enterprises, Inc. The original density was cropped, transformed, combined, deformed and rendered. The derived images and movie share its [CC BY-SA 3.0 license](https://creativecommons.org/licenses/by-sa/3.0/). Disney credits [Kevin Udy's photograph](https://coclouds.com/436/cumulus/2012-07-26/).
