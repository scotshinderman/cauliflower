# Headless Mountain

All paths below assume the default project and Downloads folders. The prepared reference is already installed. From the repository root run

```sh
s=Cahokia-study/native
python3 "$s/mountain.py"
python3 "$s/mountain.py" --suite --baseline --vdb
```

The first command emits one JSON object. The second emits a legacy baseline and six independent checks, one object per line as each completes. It also writes one OpenVDB density grid for the preset. Use `--case alternate` to run only the changed settings. These runs do not load Houdini, Metal or the viewer.

Results live in `~/Downloads/Cahokia-study/Mountain`. Follow the append-only stream with `tail -f ~/Downloads/Cahokia-study/Mountain/runs.jsonl`. Every case has its own JSON and four-column XYZR text file under `runs/<UTC timestamp>/`. The schema is `cahokia.mountain.v1`. The record identifies the capture version, case, settings, node, file paths, point count, horizontal error, zero-based worst point, elapsed seconds and optional density comparisons. A failed tolerance check returns a nonzero exit status. Baseline results are informational. Points remain in input order, in scene units. Overlap is the sum of the voxelwise minima divided by the sum of maxima. Mean and maximum errors are absolute density differences over the union bounding box.

## Parameter sweeps

Edit [mountain-plan.json](mountain-plan.json) and run from the repository root.

```sh
s=Cahokia-study/native
python3 "$s/mountain.py" --plan "$s/mountain-plan.json" --vdb
```

Each run inherits the captured preset independently. Use a unique lowercase name starting with a letter, followed by letters, digits, underscores or hyphens (64 characters total, legacy reserved). Supported overrides are element (0.01–1000), amplitude (0–100), roughness (0–1), lacunarity (1.8–3), octaves (integer 0–12) and raw (boolean). Extreme combinations can exceed the lattice coordinate range.

Omit `--vdb` for rapid point-only iterations. With it each plan entry produces a separate fog VDB. Every record includes horizontal displacement from the original input. The runner selects a reference by exact parameter equality, independent of the run name. For uncaptured settings, `reference_case`, `horizontal_error` and `pass` are null. Only the preset has a captured VDB for comparison.

## What changed

The evaluated Mountain node is Attribute Noise 2.0, running the static 3D vector Unified Noise path. This implementation covers the Basic Billowy settings, not arbitrary attribute noise. We traced the VOP-generated VEX, inspected the installed pyro noise functions, and tested the following stages independently on the same 407 Cloud Shape Generate points.

1. Use the original position divided by element size for all channels. Evaluate a **single vector OpenSimplex** field. The previous implementation phase-shifted two scalar fields. The native evaluator selects contributing vertices of the stretched 3D lattice and uses the installed HDK's permutation and gradient buffer.
2. Normalize vector samples and accumulate hybrid multifractal terrain. The pivot is 0.315176. Octaves count refinements above the initial sample. Local values drive the next weights, with per-channel energy normalization and attenuation at the ends of the range.
3. Even when the optional artist ramp is disabled, normal output passes through a histogram correction. Map the result through the measured noise CDF, then invert the desired CDF using piecewise linear interpolation. Raw mode skips this step.
4. Scale the corrected values into the signed amplitude range. Add X and Z only. Height and particle radius stay unchanged. Evaluate in single precision and compare in double precision.

The native worker reads only its basis tables, distribution curves, settings and input points to compute Mountain. The Python driver compares against Houdini's output afterward. The preset, raw, zero/one/two refinements and a second parameter set (element 4.75, roughness 0.57, amplitude 1.8, five refinements) must each stay below 0.00001 maximum horizontal distance. With `--vdb`, the downstream preset overlap must exceed 0.9999. This tests Mountain and rasterization on identical upstream data. It says nothing about matching the independent scatter.

## Build and refresh

```sh
b=/var/tmp/cahokia-native
cmake -S . -B "$b" -DCAHOKIA=ON -DCMAKE_BUILD_TYPE=Release
cmake --build "$b" --target mountain_run -j3
sh Cahokia-study/native/setup_mountain.sh
```

The last step is one-time calibration on this installation of Houdini 22.0.508. It needs hython, a local license and the HDK. It reads the sample HIP without saving changes. The local binary table is produced by UT_XNoise::data(), and compute_cdf supplies two evaluated distributions. Keep those files local. If upgrading Houdini, refresh and rerun the suite before assuming the same table layout and normalization. The fog check also uses Basic/reference.vdb from capture.py. The CLI requires calibration and never silently falls back. Shared library callers can point CAHOKIA_NOISE at a custom reference directory. Without a default table the older viewer path retains its approximate noise.

The raw C++ command can run other points without an expected result. For example, given an XYZR file at /tmp/input.points, run

```sh
/var/tmp/cahokia-native/Cahokia-study/native/mountain_run native \
  ~/Downloads/Cahokia-study/Mountain/reference /tmp/input.points /tmp/output.points \
  7 3 0.4 2.01234 8 0
```

These arguments specify element size, amplitude, roughness, lacunarity, refinement count and raw mode, respectively. The verified scope is the six captured cases.
