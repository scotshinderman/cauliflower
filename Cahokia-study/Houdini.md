# Two billowy cloud networks

The Disney volume metadata identifies Houdini 16.0.504.20/GEO_VDBTranslator. That is an export record. [Alex Nijmeh's account, page 28](https://static.chaos.com/documents/assets/000/000/194/original/Transcript__Podcast__267___Alex_Nijmeh_%E2%80%94_Head_of_Workflow_at_Walt_Disney_Animation_Studios_-_Google_Docs.pdf?1584258692#page=28) describes sculpting the public cloud from photo reference. I found no original graph. [Attila Torok's SideFX scene](https://www.sidefx.com/contentlibrary/billowy-cloud-generator/) is a separate 2023 Houdini 20 example.

I read the saved top-level SOP wiring and parameters straight from the two HIP archives. Run python3 hip_inventory.py to refresh the two text inventories from Downloads. They list direct connections and serialized parameters, including inactive values. They do not expand installed HDAs, evaluate expressions, inspect nested shading networks or cook geometry.

## billowy_cloud_generator.hip

1. Three guide lines offer horizontal, vertical and bent shapes. switch1 stores input 1 (zero-based, cloudshapefromline2). The graph flattens the result. Two surface replication passes build finer populations. The second uses a filtered subset of the first, particle scale 0.45 and up-vector falloff. The first has particle scale 1 and intersection-based direction.
2. The replicated population feeds flatten2 and vdbfromparticles8 (0.05 spacing). Profile 1 sets edge density 1, falloff 0.5 and internal density 0.5. Separately, the original and intersection shapes feed flatten3 and vdbfromparticles10. SDF smoothing, reshaping, conversion, activation and blur make a common mask for all four passes.
3. The ordering matters. The following values are saved controls in graph order.

| Billowy node suffix | Mask | Element size | Amplitude | Octaves | Iterations | Worley |
|---|---|---:|---:|---:|---|---|
| 1 | inverted | 1.82801 | 1 | 8 | 4 | off |
| 4 | normal | 0.55 | 0.45 | 8 | 2 | off |
| 2 | normal | 0.75 | 0.5 | 8 | 4 | off |
| 3 | inverted | 1 | 1 | 6 | disabled | on |

All use simplex. The first three have roughness 0.65, the last 0.5. Profile 2 restores internal density 0.5 with edge adjustment disabled. Two clips separate the body from a fog and wispy treatment. vdbcombine4 uses maximum. A later stage transforms three hero branches, clips to bounds, removes empty grids, merges fog by addition and sharpens density (coef 15). All three hero names share one upstream connection in the saved graph. Their names alone do not establish three separately cooked shapes.

## basic_billowy_cloud.hip

Cloud Shape Generate → Mountain → VDB from Particles → clip → profile → two billowy passes → second profile. A separate wispy branch rejoins at vdbcombine4. The output passes through conversion and a blur before HERO_CLOUD. This simpler network is a useful baseline for the effect of the extra mask.

## What to build first

Keep an exposed face and a buried attachment region for each reusable piece. A cut through dense cloud leaves a smooth shell even with a feathered crop. Use the original guide envelope to mask the attachment and protect exposed detail. Compare identical placements with and without that mask, including a second camera angle. Only then decide whether additional noise helps.
