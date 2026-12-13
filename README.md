# CloudSim — Native Metal Cloud Simulation and Rendering

## Experiment log and current direction

The visual target is [cloud.webp](reference/cloud.webp). Look at the bright
rim of the central tower. Smaller convex shapes repeat along the crest,
with deep valleys between groups of lobes and smoother shaded faces below.
The original project specification follows this log. Its milestones are
goals. [DESIGN.md](DESIGN.md) records the individual runs, numerical tests,
limitations and reproduction commands.

| Study | What we tried | What we learned |
| --- | --- | --- |
| Light transport | Rendered the Disney OpenVDB reference, checked attenuation analytically and compared direct light with additional scattering. | Lighting changes how legible a valley is. The silhouette is a separate test of the volume. |
| Atmospheric solver | Tested Metal advection, pressure projection, dry thermals, moist convection and a stable cap. Compared Boussinesq and anelastic projection. | Rising moist plumes were reproducible. A convincing hierarchy of swelling lobes remained elusive. |
| Existing cloud states | Tried an SCMS case and loaded a developed LMU shallow-cumulus state. Compared the restarted volume with archived motion. | The archive gave a useful evolving bank, but the shallow towers were a poor visual match for the target. |
| Free convection | Varied ground heating, entrainment, the cap and successive thermals. Replayed liquid with slower evaporation in a fixed flow. | A rising column or smoke-like trail could persist even when the liquid survived longer. |
| Directed growth | Tried a target contour, moving pyro-style sources, a buoyant shoulder and overlapping pulses down to 8 m spacing. Added turbulent flow, latent heat and evaporative cooling. | We could move the crown and change the rim without getting the large, distinct secondary lobes seen in the references. |
| Houdini and native particles | Inspected a Houdini 20 cloud network, rendered intermediate volumes and built a native sphere union with two density profiles. Animated guides, buds and neighbor contact. | The static bank was more convincing. Moving the middle as a unit looked stalk-like, and secondary puffs could appear attached. |
| Noise and motion | Compared simplex, Euclidean and Chebyshev distance, rounded caps and hybrids on an isolated sphere and two banks. | Blending all the rotating particle transforms stretched detail. Following the translations of 48 guides reduced streaking. |
| Exposed surfaces | Started with one sphere and placed smaller spheres on the exposed union at each generation. Used side lighting and removed fine noise and wisps. | The shape alone produces a hierarchy. Some isolated bumps still look pasted on, especially on smooth faces. |

### Staggered growth

In **Growth**, press **Play** or Space to grow a bare sphere into the
selected generation. Drag **Time** to pause and inspect any pose. The app
opens on the completed generation 5 shape. Choosing generation 0 isolates
the bare sphere and disables playback. Each generation setting maps its
own growth sequence onto 0–100%, so use 100% to compare completed stages.

Children start inside their moving parents. Their radii grow ahead of
their outward motion so that a rounded cap emerges gradually. Different
branches start at different times. This is procedural animation with a
fixed final shape. It does not simulate fluid motion or collision forces.

### Inspecting the studies

The local Mac build is at
`/var/tmp/cloudsim-501/hip-study/study-noise/Cloud Studies.app`.
Its [source](scenes/cumulo/viewer/) includes the Swift window, the controls
and the Objective-C++ Metal bridge. See the [build instructions](DESIGN.md#reproduction)
for the study inputs needed to recreate the bundle.

- **2 m comparison** opens three synchronized views of the same generation-2
  volume over one minute. A adds procedural generations. B evolves buoyancy
  and a passive tracer. C adds moisture and phase changes. The main peaks
  widened and remained distinct in both flow runs. Their surfaces stayed
  much smoother than A. Use **Crown height** to see the valleys hidden in
  the front view. [Experiment and results](DESIGN.md#generation-2-at-2-m)
- **Growth** isolates geometry. Compare generations 0–6 against the daylight
  crown, backlit towers or `cloud.webp`. Keep the seed fixed when stepping.
  The default seed 8 produced 1, 9, 43, 193, 894, 3,918 and 17,609 spheres.
- **Live** edits the noise on the Guides crown at frame 45.
- **Crown**, **Houdini points** and **Sphere** compare saved noise variants.
  **Motion** compares the 61-frame staggered tower sequence C with Guides.
  These cached views also work in the standalone HTML file.

## Goal

Build an offline cloud-generation and rendering system on macOS/Apple Silicon. The target is film-quality towering cumulus / cumulus congestus: large rising turrets, nested rounded cauliflower billows, coherent smaller vortices, entrainment, evaporating wisps, bright sunlit faces and soft blue-gray shadows. Use the reference photograph supplied in the original discussion as the visual target (copy it into this repository if available).

**Visual fidelity is the objective, not meteorological accuracy or real-time performance.** Simplify atmospheric physics when it does not materially affect morphology. Do not replace coherent volumetric structures with arbitrary density noise, Worley erosion, or a noisy surface shader. First produce convincing geometry through simulation. No TAA or temporal reprojection is required for offline rendering.

## Deliverables

- Native Metal Shading Language (MSL) compute kernels and C++/Objective-C++ host code.
- Configurable 3D moist-convection simulator, targeting up to 512³ cells; initial development at 64³–256³.
- Exportable scalar cloud-density grid and diagnostic fields; optional OpenVDB export.
- Standalone Metal volumetric renderer with offline progressive accumulation and HDR output.
- Automated numerical tests, reproducible scenes, documentation and profiling.
- No Python dependency for the core simulator or renderer. Python is acceptable for independent verification and plotting.

## 1. Model selection

Use a simplified Boussinesq/incompressible moist-convection model as the initial baseline. A full anelastic atmospheric LES, hydrostatic reference-state solver, prognostic TKE, precipitation and ice microphysics are **not** initial requirements. Preserve the mechanisms that produce cloud shapes: localized buoyancy, buoyant thermals and their toroidal circulation, shear instabilities, vortex stretching, moisture transport, entrainment, condensation, evaporation, and latent-heat feedback.

Use z as vertical; all coordinates and model parameters have documented SI units or explicitly defined nondimensional units. A starting domain is 2 km × 2 km horizontally, with configurable vertical extent (e.g. 3 km). Use independent dx, dy, dz throughout. Larger cloud systems may eventually require wider/taller domains and more cells. Do not silently interpret a 512³ grid as isotropic if the domain is not cubic.

### Governing equations

Let u be velocity, p kinematic pressure, θ a temperature/potential-temperature-like prognostic scalar, q_t total water mass fraction, q_l liquid water mass fraction, and b buoyancy:

```
∂u/∂t + (u·∇)u = -∇p + ∇·(2 ν_eff S) + b e_z + f_conf
∇·u = 0
S = (∇u + ∇uᵀ)/2
Dθ/Dt = ∇·(κθ ∇θ) + Qθ + Q_latent
Dq_t/Dt = ∇·(κq ∇q_t) + Qq
ν_eff = ν + ν_SGS
```

Use a consistent thermodynamic interpretation: if θ is a dry temperature-like scalar, include latent heat explicitly; if θ_l is liquid-water potential temperature, conserve it during saturation adjustment and do not add latent heating twice. Document the selected formulation and its limitations.

A useful first saturation law is `q_s(θ,z) = q_ref exp(a(θ-θ_ref) - b_z z)`, with parameters chosen to establish an initially unsaturated boundary layer and a cloud base at a plausible altitude. This is an artistic approximation, not a validated atmospheric equation of state. Alternatively use a hydrostatic pressure profile and a standard saturation-vapor-pressure approximation if that is simpler to calibrate.

At equilibrium, `q_l = max(0, q_t - q_s)` and `q_v = q_t - q_l`. With explicit latent heat, solve for temperature and liquid water jointly so that condensation heats and evaporation cools, while total water is conserved. One convenient dry-temperature formulation uses conserved moist enthalpy `h = c_p T + L_v q_v`; solve `c_p T + L_v min(q_t,q_s(T,z)) = h` by a bounded scalar root solve. Ensure nonnegative water and verify saturation adjustment conserves total water and the chosen enthalpy approximation.

Compute buoyancy relative to a background profile, e.g. `b = g[(θ-θ_env)/θ_ref + 0.61(q_v-q_v,env) - q_l]`, or a documented simplified equivalent. Never make the background atmosphere accelerate simply because it is stratified. Use a stable inversion with an increasing background potential-temperature profile above the desired cloud layer; configure its height and strength. A sponge near the top damps perturbations. Implement sensible and latent surface fluxes or localized near-ground thermal/moisture source regions. For visual development, intermittent spatially varying thermals are preferable to uniform forcing.

### Boundary conditions

- Periodic x/y by default for the solver; render/crop away from periodic seams or use a sufficiently padded domain.
- Impermeable free-slip top and bottom (normal velocity zero); prescribed scalar surface fluxes; zero normal scalar flux at top unless otherwise specified.
- Apply boundary conditions consistently in advection, diffusion and projection. The pressure Neumann condition must match the desired normal velocity; avoid a pressure correction that reintroduces normal flux.
- Top sponge should relax velocity and thermodynamic perturbations toward the environment. Reapply projection after forces as needed.

## 2. Numerical solver

### MAC grid and data layout

Use staggered face-centered velocities and cell-centered scalars/pressure. For Nx × Ny × Nz cells, u_x has (Nx+1) × Ny × Nz faces, u_y has Nx × (Ny+1) × Nz, u_z has Nx × Ny × (Nz+1), with periodic seam handling explicitly defined. Use structure-of-arrays buffers or textures; define indexing and strides in shared host/device headers. Use float32 for the initial solver and pressure. Consider reduced precision for rendering only after validation. All dispatches need bounds checks for nonmultiple dimensions.

### Projection: geometric multigrid

Use a compatible discrete divergence D and gradient G:

```
D u = (u_right-u_left)/dx + (v_front-v_back)/dy + (w_top-w_bottom)/dz
L = D G
L p = D u* / dt
u_new = u* - dt G p
```

For kinematic pressure there is no extra density factor. Implement anisotropic spacing, periodic horizontal boundaries and vertical Neumann boundaries. Pure Neumann/periodic pressure has a constant nullspace: enforce RHS compatibility and choose a zero-mean pressure gauge. Diagnose net boundary flux rather than masking an inconsistent RHS. Use a consistent residual sign convention (e.g. r = rhs - Lp).

Build a geometric hierarchy with coarsening, cell-centered restriction (volume average), boundary-aware trilinear prolongation, pre/post smoothing (weighted Jacobi with ping-pong or red-black Gauss–Seidel with separate dispatches), coarse solve and V-cycles. Recompute spacing at each level. Use a consistent coarse-grid operator; test transfer operators and boundaries. Initial smoother and V-cycle counts configurable; terminate by residual and post-projection divergence tolerances, not just a hard-coded iteration count. Avoid in-place parallel read/write hazards. Use GPU reductions for residual norms and mean removal; avoid unnecessary CPU/GPU synchronization.

### Advection

Baseline: semi-Lagrangian predictor-corrector MacCormack, with midpoint/RK2 characteristic tracing, trilinear interpolation, backward transport and a local extrema limiter based on the predictor's departure stencil:

```
q_f = A_dt(q_old)
q_b = A_-dt(q_f)
q_new = q_f + 0.5*(q_old - q_b)
```

Use the same frozen advecting velocity for forward/backward correction, sample each MAC component at its actual face location, and correctly implement wall/periodic departures. Clamp or revert to predictor where correction violates donor bounds. Keep water nonnegative. MacCormack is not conservative: measure mass drift and numerical diffusion. For moisture and thermodynamic scalars, make conservative finite-volume MUSCL or WENO5 + SSP-RK3 an optional later transport method; do not implement every method before establishing a working baseline. Use CFL limits for accuracy and explicit diffusion/forces, even when semi-Lagrangian transport is stable for larger steps.

### SGS turbulence

Provide runtime-selectable `None`, `Smagorinsky`, `WALE`. These are dissipative models and do not explicitly create missing eddies. Avoid excessive SGS viscosity and scalar diffusivity. Set `Δ = cbrt(dx*dy*dz)` and configurable turbulent Prandtl/Schmidt numbers.

Smagorinsky:

```
ν_SGS = (Cs Δ)^2 sqrt(2 S:S)         Cs ≈ 0.17 initially
```

WALE, with g_ij = ∂u_i/∂x_j, H = g*g (matrix product), and Sd = sym(H) - I trace(H)/3:

```
ν_SGS = (Cw Δ)^2 (Sd:Sd)^(3/2) / [(S:S)^(5/2) + (Sd:Sd)^(5/4)]
```

Start with Cw ≈ 0.5, handle zero denominator robustly, and document coefficients as tunable rather than universal. Reconstruct gradients consistently on the staggered grid. Implement variable viscosity using conservative stress divergence, not simply ν(x) times the Laplacian. Include explicit diffusion stability limits or a suitable implicit scheme.

Optional vorticity confinement (off by default for baseline comparisons): `ω = curl(u)`, `N = ∇|ω| / (|∇|ω|| + ε)`, `f_conf = C_conf Δ (N × ω)`. This injects rotational motion; C_conf must have units consistent with the chosen formulation. Keep independently tunable and verify it does not generate grid-scale ringing or overwhelm buoyancy.

### Time stepping

Document operator splitting. An initial sequence: choose dt; advect momentum and scalars; apply diffusion, heat/moisture sources and saturation adjustment; compute buoyancy and optional confinement; update momentum; enforce boundary conditions; project; enforce/check boundary conditions; diagnose/export. If higher-order accuracy is required, revisit splitting and use appropriate stage projections. Use explicit stability restrictions and log dt, divergence, moisture budget, energy and peak velocity. Seed reproducible small perturbations in initial velocity/thermal sources to break symmetry, not in the final density.

## 3. Morphology and multiscale refinement

The reference has coherent nested rounded billows, not just a noisy silhouette. A rising thermal produces toroidal circulation through horizontal buoyancy gradients. Its deformation, shear instability, vortex stretching and interaction with later thermals produce smaller coherent features. Moisture transport and condensation/evaporation reveal these structures.

Start with the dense solver and inspect rising thermals, vortex rings and interacting updrafts. Use a grid convergence/morphology study at 128³, 256³ and 512³. An engineering heuristic is that an eddy needs ~6–12 cells across to be meaningfully resolved (not a guarantee). A 2 km horizontal domain at 512 cells gives dx≈3.9 m, so tens-of-meters billows are plausible, but meter-scale turbulence is not resolved.

If necessary, investigate **velocity refinement** rather than density erosion:

- Wavelet turbulence: estimate unresolved energy from coarse flow, construct high-frequency velocity detail and advect fine moisture/thermal scalars. For spatially modulated vector potential A, use `u_detail = curl(a A)` or project the resulting field; multiplying a divergence-free field by varying amplitude alone does not preserve divergence-free flow. Use temporally coherent advected coordinates and fine-grid CFL controls.
- Localized vortex particles/rings: persistent coherent velocity structures, spawned in appropriate shear/buoyancy regions; investigate only after a validated baseline.
- Adaptive or block-sparse refinement around active cloud regions: potentially valuable but adds pressure/interface complexity. Do not implement AMR in the first milestone.

No required procedural density modification. Any optional artistic refinement must be separately switchable and evaluated against the unmodified field. Do not assume that Worley noise or fractal surface displacement generates nested billows.

## 4. Native Metal offline renderer

Keep renderer and simulator separable. The renderer can consume exported density independently, and optionally share GPU resources with the simulator. Use the Disney Animation cloud volume as an independent test asset (not bundled): https://disneyanimation.com/resources/clouds/ . This helps distinguish simulation morphology problems from lighting problems. Blender Cycles (Metal) and Mitsuba 3 (CPU on Mac) are optional independent reference renderers.

### Baseline volume ray caster

One compute thread per pixel; generate camera rays; robust ray/AABB intersection (including zero direction components and cameras inside); trilinearly sample density from a 3D texture; integrate front-to-back. Density is nonnegative. Prefer world-space extinction in m⁻¹, or clearly document a density-to-extinction multiplier. For each segment of length ds:

```
τ_seg = σ_t ds
α = 1 - exp(-τ_seg)
L += T_view α ω0 S
T_view *= exp(-τ_seg)
L_final = L + T_view L_sky
```

Here ω0 is scattering albedo and S is incoming-light source divided by the scattering coefficient as appropriate to the adopted radiance convention (for direct sun, incident directional irradiance × phase × transmittance, plus approximate ambient/multiple scattering). Use stable small-τ computation if needed, final partial step, early termination, linear HDR and premultiplied alpha if exporting a separate cloud pass.

Henyey–Greenstein phase function:

```
p(μ,g) = (1-g²) / [4π (1+g²-2gμ)^(3/2)]
```

If d is the camera-to-sample ray direction and l points from sample to sun, `μ = dot(d,l)` (both physical propagation directions are their negatives). Normalize directions. Start with g≈0.85, and allow artistic controls. Use sky illumination and a directional sun. Initially integrate shadow rays directly to validate; then cache sun optical depth:

```
τ_sun(x) = integral along x+s*l of σ_t ds to volume exit
```

For arbitrary sun directions, start with direct shadow integration into a lower-resolution 3D cache or light-aligned volume with prefix integration; compare cache against direct integration before relying on it. Use cache invalidation when density or sun changes. Interpolate optical depth, not necessarily transmittance; measure bias at boundaries.

### Multiple scattering and final frames

Single scattering tends to make dense clouds excessively dark. Start with an explicitly heuristic multi-octave approximation:

```
S_sun ≈ E_sun sum(k=0..K-1) a^k p(μ, g*c^k) exp(-b^k τ_sun)
```

Typical starting controls a,b,c≈0.5, K=3–6. This is not energy-conserving or a validated scattering solution. Tune against the reference and optionally an independent volume path tracer. Add blue sky fill and a physical or procedural sky background. If the approximation fails, implement or use full multiple-scattering Monte Carlo volume path tracing instead. Do not claim path-tracing accuracy for the heuristic.

Progressive independent subpixel/ray-step jitter, linear accumulation and offline convergence tests; no TAA or temporal reprojection. Output OpenEXR (optional dependency) or another documented float HDR format, plus tone-mapped preview. Add hierarchical max-density occupancy/empty-space skipping only after baseline correctness; ensure conservative skip bounds. Render at 4K/8K as hardware permits. A plain ray caster is small compared with the simulator; avoid overengineering early rendering.

### Optical density

For artistic simulation use a tunable conversion from q_l or liquid-water content to extinction. If q_l is a specific humidity/mass fraction, `LWC = ρ_air q_l`; if it is a dry-air mixing ratio use dry-air density instead. For a representative effective droplet radius r_e and extinction efficiency ≈2:

```
σ_t ≈ 3 LWC / (2 ρ_water r_e)
```

All quantities SI. A typical initial r_e is 10 μm; film appearance, not microphysical accuracy, determines tuning. Export raw liquid water separately from optical extinction to preserve flexibility.

## 5. Resources, memory and serialization

A dense float32 scalar at 512³ costs 512 MiB; 20 scalar-equivalent working fields cost 10 GiB before staggering, multigrid, renderer, and other allocations. At 256³ this is 1.25 GiB. Account for actual per-resource size and Metal device limits (`maxBufferLength`, texture dimensions, recommended working set). Query hardware, allocate lazily, reuse scratch only with correct synchronization and avoid unnecessary copies. Start with private GPU resources and explicit staging for readback as appropriate. Batch command encoders and measure bandwidth/dispatch overhead. Do not assume the user's Mac has enough unified memory for all 512³ fields.

Baseline portable output: raw little-endian float32 scalar data with a JSON sidecar specifying schema version, dimensions, axes, strides/order (x fastest), cell centering, world-space origin, spacing, units, simulation time and field meaning. Validate byte counts and finite values. Optionally provide OpenVDB and Mitsuba VOL adapters; store transforms and units correctly. Export `liquid_water`, `density` (optical extinction), and optionally temperature, vapor, buoyancy, velocity and eddy viscosity. For staggered velocity, record layout or export a clearly defined cell-centered reconstruction.

## 6. Suggested repository structure

```
CloudSim/
  README.md                # this specification
  DESIGN.md                # detailed discrete operators and resource layout
  CMakeLists.txt
  src/
    MetalContext.mm
    Simulation.mm
    Multigrid.mm
    VolumeIO.cpp
    Renderer.mm
    sim_main.mm
    render_main.mm
  include/
    Grid.hpp
    Parameters.hpp
  shaders/
    Grid.metal
    Advection.metal
    Multigrid.metal
    Projection.metal
    Thermodynamics.metal
    Turbulence.metal
    VolumeRenderer.metal
  scenes/
    rising_thermal.json
    interacting_thermals.json
    cumulus.json
  tests/
    ProjectionTests.mm
    MultigridTests.mm
    AdvectionTests.mm
    ThermodynamicsTests.mm
    RendererTests.mm
```

Adapt filenames and build organization as necessary. Prefer modern C++ and Objective-C++ host integration, native Metal APIs, and a command-line interface for reproducible headless execution. Document actual dependencies and build/run commands. Use the installed macOS SDK and deployment target; do not guess the GPU family or OS support.

## 7. Implementation milestones and acceptance tests

1. **Infrastructure:** build and run a minimal Metal kernel, validate indexing, face locations, dispatch and readback. CPU reference for small grids; log device and memory requirements.
2. **Projection:** manufactured periodic/Neumann Poisson solution, residual reduction over V-cycles, constant-nullspace handling, discrete D/G compatibility, projection of known divergent field, near-zero post-projection divergence and wall flux. Verify convergence at multiple resolutions.
3. **Transport and momentum:** constant preservation, translation of smooth scalar and compact blob, limiter bounds, mass drift, diffusion stability, vortex ring or other rotating-flow test. Test seams and anisotropic grids.
4. **Moist convection:** verify saturation adjustment, conservation of total water and selected moist enthalpy, condensation heating/evaporation cooling, dry ambient equilibrium, controlled rising thermal and entrainment. Configure surface fluxes/inversion to form visible cloud bases and turrets. Compare SGS off/Smagorinsky/WALE with identical initial conditions.
5. **Renderer:** analytic constant-density slab transmittance, empty volume, camera inside, phase orientation, direct vs cached shadows, step-size and sample-count convergence. Render an independent cloud asset before judging the simulator. Implement renderer early in parallel with fluid work if useful.
6. **Cloud system:** interacting thermals and nested billows, inspect slices, density histograms and multiple camera views. Compare 128³/256³/512³ with equivalent physical parameters and quantify memory/runtime. Select snapshots by morphology rather than merely maximizing turbulence. Add refinement only if a specific missing scale is evident.
7. **Final quality:** HDR final-frame output, sky/sun, multiple-scattering approximation versus reference, no temporal dependencies for still rendering. Archive scene parameters, random seed, dt policy and software/hardware details.

Do not declare any milestone complete without the relevant tests. Numerical accuracy and visual acceptance are separate. Actual cloud resemblance cannot be guaranteed without running and inspecting results; the original photograph is the visual acceptance reference.

## 8. Research leads

- Hädrich et al., *Stormscapes: Simulating Cloud Dynamics in the Now* (2020): graphics-oriented atmospheric cloud simulation.
- Bouthors and Neyret, *Modeling Clouds Shape* (2004): explicit hierarchical cloud geometry; relevant as an alternative to generic noise.
- Kim et al., *Wavelet Turbulence for Fluid Simulation* (2008): coarse-to-fine velocity synthesis.
- Goswami and Neyret, *Real-Time Landscape-Size Convective Clouds Simulation and Rendering* (2016): Lagrangian convection approach.
- Disney cloud dataset: https://disneyanimation.com/resources/clouds/

These are research leads, not required dependencies. Verify original papers and implementation details before adopting specific methods.

## 9. Instructions for Codex / implementation agent

Use this README as the project brief. First inspect the local repository and available macOS/Metal SDK, then write DESIGN.md with the specific discrete operators, boundary conditions, units, resource allocations and time-stepping choices. Implement in small, buildable increments, adding tests at each stage. Prefer actual compiler execution and GPU tests over untested code dumps. If hardware or dependencies are unavailable, state exactly what could not be run. Avoid silently adding complex atmospheric models, density noise, external frameworks or real-time rendering constraints. Record deviations and numerical limitations in DESIGN.md. Prioritize a correct projection, coherent rising moist thermals, a useful independent volume renderer, and reproducible output before advanced multiscale synthesis.
