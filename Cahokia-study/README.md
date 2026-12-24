# Cahokia cloud study

Start with the [native pipeline](native/README.md), [build and run commands](native/BUILD.md#native-workflow) or [seed 999 animation comparison](native/BUILD.md#animate-the-shoulder). For historical reference data use [the recovery script](native/BUILD.md#recover-a-deleted-downloads-folder).

The [native app](native/README.md) opens the 28-node Basic Billowy graph at HERO_CLOUD.
See [build and reproduction](native/BUILD.md) for the app, the headless tools and the reference captures.
Source lives in ~/dev/cauliflower, builds in /var/tmp and generated data in ~/Downloads/Cahokia-study.

* [Node map](native/Nodes.md) follows the point data, density grids and separate wisp and body branches.
* [HIP inventories](Houdini.md) distinguish the Basic scene from the larger Billowy Cloud Generator.
* [Renderer notes](native/renderer-notes.md) cover Metal lighting, path tracing and sampling tests.
