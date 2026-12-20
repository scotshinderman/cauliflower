# Cloud Shape Generate

The headless C++20 generator implements the Basic Billowy mediocris profile. It generates XYZR particles without a HIP, SDK, Houdini license, precomputed noise, reference geometry, Metal or OpenVDB. The Python wrapper writes JSON Lines. From this directory run

```sh
b=/var/tmp/cahokia-native/Cahokia-study/native
mkdir -p "$b"
clang++ -std=c++20 -O3 ShapeMain.cpp -o "$b/shape_run"
python3 shape.py --seed 42 --length 2.4 --width .35 --secdisp .85 --shapeoffset 19
```

The existing project build also provides the shape_run target. For C++ only, use a fresh output directory for each run.

```sh
"$b/shape_run" "$HOME/Downloads/Cahokia-study/Shape/example" 42 2.4 .35 1 19 .85 1 2 3
```

Arguments after the directory follow the order in shape_cases.py. They are seed, length, width, shapedistort, shapeoffset, secdisp, scalemin, scalemax and secniter. Omitting all nine uses the default profile. Point separation and fusion width are fixed at 0.1 before the final 10× scale. Files shape1.points through shapeN.points contain the flattened, scaled result after each growth pass. Intermediate files use unscaled coordinates. The wrapper writes under ~/Downloads/Cahokia-study/Shape/independent.

## Model

* Width controls the number of parallel guides. Distort them with planar Perlin fBm, center their joint bounds, then resample by arc length. The common noise phase (0.92, 0.38) was fitted to the original guide pair. No per-seed fitting occurs.
* The radius seed changes the primary scalar field. Shape offset changes the guide gradients, scatter, permutation and secondary noise. Simplex fBm with a smooth distribution remap approximates the primary scloud and secondary simplex fields. Random streams differ from VEX.
* Place three samples per guide site using digitally shifted Sobol points. Orient the next scatter by each root normal. Shuffle the population using a deterministic Fisher–Yates permutation. Systematically select about 7/40 of eligible newborns, based on the development emission counts. This reduces the variation from independent 20% Bernoulli selection. Emit five children per selected parent, lift by parent radius times secdisp and modulate their radii.
* Average occupied cells in sparse tree order only on the output branch. Clamp sphere bottoms to the ground and scale to scene units. The live population is never reduced.

## Validation

```sh
python3 shape.py --suite
```

The suite uses existing public SOP outputs under independent/validation. Only to refresh those references, run the following before comparing.

```sh
h=/Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources/bin/hython
"$h" capture_shape_cases.py "$HOME/Downloads/Cahokia-study/Shape/independent/validation"
```

Each case runs twice and checks byte equality of every particle stage. The report uses population statistics and front/top silhouette intersection over union, sampled at 0.1 scene units. The baseline compares two different Houdini radius seeds within the same profile. The first 30 development cases use seeds 1–5. The next 30 change radius seeds within those profiles. Another 20 change the guide offset and dimensions together. Summary percentages average absolute per-case relative errors. Identical geometry is not expected. comparison.html uses depth-tested spheres before Mountain and volume shading.

The former shape.py replay is available as shape_replay.py with the shape_probe target. It remains separate for numerical diagnostics and the existing viewer. Its cached samples and Mountain's local tables are not part of shape_run.
