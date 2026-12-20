# Cahokia cloud study

Open comparison.png for the reference crop (left) and Metal render (right). soft.png is another light direction and fill on exactly the same volume. The reference is used only to guide composition and make the comparison.

## Reproduce

Run `sh ~/dev/cauliflower/Cahokia-study/run.sh` on Apple Silicon with Xcode tools, Homebrew OpenVDB, TBB, ffmpeg and the original Disney dataset in ~/Downloads/wdas_cloud. To reproduce soft.png, substitute soft.metal for study.metal in the build.sh shader definition. The C++ program assembles the field in memory. No files in the simulator project are changed.

assembly.txt starts with minimum and extent for each of X,Y,Z. Each following row is a reusable selection and placement, in this order.

    name  sourceU V W  radiusU V W  targetX Y Z  scaleX Y Z  rotationDegrees featherFraction

The source frame is (-Disney Z, Disney Y, Disney X). Target axes point right, up and toward the viewer. A negative horizontal scale mirrors the spire. The four named lower skirts in study.cpp are compressed below the selection center to bring the original boundary into the piece. Each sample is trilinearly interpolated from the half-resolution VDB, multiplied by a smooth ellipsoidal taper and merged by maximum density. The bank is a reduced copy of essentially the entire volume. The other ten selections overlap and some reuse the same features. No procedural noise or simulation.

atlas.png reads left to right by row, using the quarter-resolution dataset for a quick preview.

* Bank, crest, west, spire
* East, bridge, balcony, step
* Flank, wisp, base

To regenerate the atlas run `python3 atlas.py >atlas.txt` then `./study ~/Downloads/wdas_cloud/wdas_cloud_quarter.vdb atlas.txt .48 atlas.pfm` and `ffmpeg -i atlas.pfm.ppm atlas.png`. Smooth cut faces are visible here. They need to be buried or turned away from camera. The assembled scene was composed for this angle only.

The Metal renderer is adapted from the local preview renderer. It integrates an orthographic ray through 800 × 500 × 719 density samples, approximates multiple scattering with four attenuation scales and estimates sky fill with additional shadow rays. There is a height-dependent haze in the main version. This is an artistic approximation. No Hyperion or Mitsuba rendering was used. The bundled Disney README discusses efficiency and fireflies in its legacy Mitsuba example. That caveat does not establish a limitation of Mitsuba 3.

## Credits and license

Render, atlas and comparison licensed under [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). Adapted from the [WDAS Cloud Data Set](https://www.disneyanimation.com/resources/clouds/), © 2017 Disney Enterprises, Inc., CC BY-SA 3.0. Volume cropped, transformed, combined and relit. Disney credits [Kevin Udy's reference](https://coclouds.com/436/cumulus/2012-07-26/). [Cahokia 1](https://commons.wikimedia.org/wiki/File:Cahokia_1.jpg) by Carptrash, CC BY-SA 3.0, cropped to 768 × 480 for comparison.
