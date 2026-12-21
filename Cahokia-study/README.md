# Cahokia cloud study

Start with the [native pipeline](native/README.md), [build and run commands](native/BUILD.md#native-workflow) or [seed 999 animation comparison](native/BUILD.md#animate-the-shoulder). For historical reference data use [the recovery script](native/BUILD.md#recover-a-deleted-downloads-folder).

The [native app](native/README.md) opens the 28-node Basic Billowy graph at HERO_CLOUD.
See [build and reproduction](native/BUILD.md) for the app, the headless tools and the reference captures.
Source lives in ~/dev/cauliflower, builds in /var/tmp and generated data in ~/Downloads/Cahokia-study.

* [Node map](native/Nodes.md) follows the point data, density grids and separate wisp and body branches.
* [HIP inventories](Houdini.md) distinguish the Basic scene from the larger Billowy Cloud Generator.
* [Renderer notes](native/renderer-notes.md) cover Metal lighting and the Disney assembly regression checks.

## Disney assembly archive

The original study cropped and placed eleven pieces of the Disney VDB to approximate the Cahokia photograph. The assembly editor remains available with ⌘1. The [cut mask](Masking.md) and [crown motion](Experiment1/README.md) belong to this assembly. Neither contributes density to Basic Billowy.

The historical renders live in ~/Downloads/Cahokia-study. Open comparison.png for the reference and Metal render or atlas.png for the source pieces. The scripts in this directory reproduce the earlier study. Current app code and its bundled assembly.txt are in native/.

## Credits and license

Render, atlas and comparison licensed under [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). Adapted from the [WDAS Cloud Data Set](https://www.disneyanimation.com/resources/clouds/), © 2017 Disney Enterprises, Inc., CC BY-SA 3.0. Volume cropped, transformed, combined and relit. Disney credits [Kevin Udy's reference](https://coclouds.com/436/cumulus/2012-07-26/). [Cahokia 1](https://commons.wikimedia.org/wiki/File:Cahokia_1.jpg) by Carptrash, CC BY-SA 3.0, cropped to 768 × 480 for comparison.
