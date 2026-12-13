# CloudSim design

## Image and first experiments

The original image in reference/cloud.webp shows a central asymmetric tower, a rightward cap with a ragged tip, and a deep shaded recess above smaller foreground towers. Rounded relief is visible across the lit face. Compare silhouettes and interior shading separately at fixed framing. Matching this composition is aspirational. The first dynamics experiment is a single moist thermal with a rolling head visible from two viewpoints.

Develop the renderer independently using the user's Disney asset directory, starting with wdas_cloud_sixteenth.vdb. Use its named float density grid, index-to-world transform and bounding box (indices can be negative). The dataset uses y-up in its Mitsuba camera. Preserve its native coordinates in the renderer. Simulation scenes use z-up. Start with the supplied camera and sun, compare to the supplied Mitsuba frame, and use the Hyperion image for qualitative inspection. Leave the asset external. Record file variant, sampling, exposure and lighting for each comparison.

## Discrete state

Use metres, seconds, velocities in m/s, kinematic pressure in m²/s². Configure each axis separately, initially 2000 × 2000 × 3000 m. Cell (i,j,k) is centered at origin + (index + 0.5) multiplied componentwise by spacing. Each MAC component has zero offset on its own axis, half offsets on the other two and one extra face on its own axis. Flatten x fastest using each field's actual extents. Write the periodic high x/y face from the low face before stencils. At vertical walls set w=0, extend tangential components evenly and w oddly. Wrap lateral departures modulo physical length.

Use cell-centered D as the sum of high minus low face velocities divided by directional spacing. Use G on each internal face as right minus left cell pressure divided by spacing (wrapped on horizontal seams). Wall G is zero after enforcing wall velocities. L=DG gives neighbor differences weighted by inverse squared spacing, omitting missing vertical neighbors. Solve Lp=Du*/dt, then subtract dt Gp. Check integrated divergence against net wall flux before subtracting roundoff mean. Set pressure mean to zero. With residual r=f-Lp, post-projection divergence should equal dt r to rounding.

Coarsen even axes by two while retaining odd axes, stopping when further halving is impossible. Use volume averaging and cell-centered linear prolongation with periodic/even ghosts. Rediscretize L at each spacing. Two weighted Jacobi sweeps (weight 2/3) before and after coarse correction, ping-pong, correcting by r/diag(L). Solve the mean-free coarse problem to residual tolerance. Reduce RMS and infinity norms on device. Start with relative RMS residual 1e-5 and max corrected divergence 1e-5/s, report nonconvergence at the cycle cap. Tune against float32 accuracy and spacing anisotropy.

## Split timestep

1. Freeze projected velocity. Limit dt by the configured maximum, advective accuracy (dt times sum of axis maximum speeds/spacing <= 0.8), acceleration displacement and explicit diffusion. For variable stress use a conservative operator row-sum bound for the explicit Euler step with safety margin. Recheck after strong source pulses.
2. Trace midpoint RK2 departures at actual staggered positions. Trilinearly sample each source lattice. Apply forward/backward MacCormack with the same frozen velocity, then clamp corrected values to original departure donor extrema. Measure total-water mass drift and extrema each step.
3. Transport moist enthalpy h in J/kg and total water qt in kg/kg. Apply conservative diffusive flux differences with face-averaged diffusivity. At the ground add sensible heat and vapor flux per unit air mass in the first layer, adding Lv times vapor input to h. Use smooth localized source pulses with recorded seeds. Insulate the lid. Relax perturbations exponentially in the top sponge.
4. For a temperature-like T use qs=qref exp(a(T-Tref)-bz z). Given nonnegative qt, bisect cp T + Lv min(qt,qs) - h on [(h-Lv qt)/cp,h/cp]. Set qv=min(qt,qs), ql=qt-qv. This single adjustment includes latent heating. Choose the environmental T and unsaturated vapor profiles together and initialize h consistently. Increase environmental T above inversion height. Buoyancy g[(T-Tenv)/Tref + 0.61(qv-qvenv)-ql] vanishes in ambient equilibrium. Interpolate to interior vertical faces.
5. Center normal strain at cells and shear stress on edges, averaging positive viscosities to edges. Difference adjacent stresses across each momentum control volume. For SGS reconstruct collocated velocity gradients by centered averaging of staggered derivatives. Smagorinsky uses (Cs Δ)² sqrt(2 S:S), WALE uses (Cw Δ)² (Sd:Sd)^(3/2)/[(S:S)^(5/2)+(Sd:Sd)^(5/4)], with zero output for zero denominator, Sd the traceless symmetric part of the matrix square of the velocity gradient, Δ the geometric mean spacing. Baseline SGS off. Optional confinement adds C Δ N×curl(u), C in 1/s. Project after all forces and sponging, resynchronize faces, then diagnose.

## Metal resources and interchange

Use float32 private SoA buffers for velocity old/new (six staggered fields), h/qt old/new (four scalar fields), optional diagnosed ql, temperature and viscosity. Reuse two predictor/corrector buffers sized for the largest active lattice once each field completes, keeping frozen velocities alive. Allocate each multigrid level's rhs, pressure pair and residual separately. If all axes halve, hierarchy storage approaches 4 × 8/7 scalar equivalents. A 512³ float field is 512 MiB before staggering. Compute actual byte products with checked host sizes, compare each buffer to maxBufferLength and total live allocation to recommendedMaxWorkingSetSize. Never silently reduce resolution. Use ordered compute passes and explicit blit to shared staging at export/test boundaries. Batch residual reductions between CPU convergence checks. Record command timing, allocation and grid sizes.

Export little-endian float32, x fastest, with versioned JSON dimensions, strides, cell centering, lower-corner origin, spacing, units, time and field name. Validate sizes and finite values. Export ql and extinction separately, with extinction = 3 rho_air ql/(2 rho_water r_eff) in 1/m. OpenVDB import is a renderer adapter with its own transform and extinction scale. Dense upload is appropriate for reduced assets. Full Disney resolution needs a preflight and eventually sparse bricks or a sparse traversal.

## Light transport

Intersect the world ray with the volume, handling parallel slabs and inside origins. Clip the last segment. Integrate piecewise constant extinction with alpha=-expm1(-sigma ds), front-to-back premultiplied radiance, and attenuated background. Use a normalized sample-to-sun direction and camera-to-sample direction for HG cosine. Start with direct secondary optical depth, then validate a lower-resolution optical-depth cache, keyed by density, transform, scale and sun direction. Add sky fill and a heuristic sum of attenuated HG lobes with progressively reduced anisotropy. Compare each lighting change with the same VDB and camera. Accumulate independent jittered samples in linear float before exposure and preview encoding. Save linear HDR alongside previews.

## Build and acceptance sequence

Build with CMake and the macOS SDK. Runtime MSL compilation permits testing without the optional offline Metal compiler component.

1. Check all four lattice extents and world coordinates against an independent CPU enumeration on an anisotropic, non-threadgroup-aligned grid. Verify private-buffer dispatch and staged readback.
2. Independently exercise VDB ingestion and renderer lighting on the small Disney file. Check empty media, known optical depth, camera inside, phase sign, direct versus cached shadows and step/sample convergence before renderer acceptance.
3. For projection, test D/G adjointness, constant nullspace, manufactured periodic cosine × wall-Neumann modes, second-order spatial convergence and divergent-field projection at several resolutions. Record cycle residuals and wall flux.
4. Test transport under constant fields, periodic translation of a smooth blob and rotating flow. Report extrema, L2 error and integrated mass drift. Verify stress damping and diffusion timestep limits.
5. Test saturation/evaporation and enthalpy closure, ambient rest, single rising thermal, then interacting thermals. Compare SGS choices at fixed seed. Render two views and plot ql and vorticity sections.
6. Compare equivalent physical scenes at 128³, 256³ and only memory-permitting 512³. Record timing, seed, dt history, hardware and peak storage. Pursue velocity refinement only for a measured deficit in coherent billow scale.

## Current build and evidence

On Apple M2 the reported recommended working set is 5,726,633,984 bytes. Dense 512³ development exceeds this budget with the proposed live fields. The macOS 27.2 SDK host build and runtime-compiled Metal grid test passed for all four layouts. The standalone offline Metal toolchain component was unavailable. GPU execution required access outside the command sandbox.

The first renderer uses a shared R32Float texture, a dense CPU staging vector capped at 256 MiB, and shared float4 output. It supports the Disney axis-aligned positive-scale float fog grid with stored active bounding-box metadata. The current single-view preview uses the dataset camera and direct light marches, plus four heuristic scattering terms and constant sky fill. Linear PFM rows run bottom to top; the companion PPM is exposed and sRGB-encoded. These are first-frame results. Independent scattering validation, progressive sampling, cache validation and general camera controls remain open. The local Mitsuba 3 source checkout is at ~/dev/mitsuba3. A future comparison can convert the VDB to Mitsuba's grid volume format and port the supplied 0.5 scene, preserving the grid transform and unit scale.

Build and run from the project directory (Homebrew OpenVDB 14, CMake, Apple Clang):

```sh
work="/var/tmp/cloudsim-$(id -u)"
mkdir -p "$work/frames"
cmake -S . -B "$work/build" -DOpenVDB_DIR="$(brew --prefix openvdb)/lib/cmake/OpenVDB"
cmake --build "$work/build"
ctest --test-dir "$work/build" -V
"$work/build/cloud_render" ~/Downloads/wdas_cloud/wdas_cloud_eighth.vdb "$work/frames/frame.pfm"
```

Disney cloud data and derived preview: Copyright 2017 Disney Enterprises, Inc., CC BY-SA 3.0 Unported (https://creativecommons.org/licenses/by-sa/3.0/). The preview uses the eighth-resolution density, rendered with CloudSim lighting.

## First transport and pressure tests

The analytic_transport CTest dispatches the render shader's production camera integration and sun-depth functions on uniform textures with prescribed rays. The slab occupies its entire bounding box. Use clamp-to-edge during in-box sampling so trilinear interpolation preserves constant cell values through the outer half cell. Ray/box clipping defines the vacuum outside. Three extinction values, three step sizes and four ray geometries give 36 comparisons to closed-form opacity and optical depth. Maximum absolute error on M2 was 6.0e-6. This test covers attenuation. Lighting convergence is still open.

The cloud_projection library now applies D to supplied staggered face velocities, solves for pressure with Metal V-cycles and corrects all three face arrays. Callers supply consistent horizontal seam copies and zero normal wall velocities. The first implementation allocates shared level buffers per call, uses 40 weighted Jacobi coarse sweeps, and performs double-precision diagnostic reductions and mean removal on the CPU. The outer solve checks residual and predicted divergence after each cycle. For production timestepping, retain the hierarchy and pipelines across steps and move reductions to the GPU. Odd axes are held fixed, so large odd dimensions may converge slowly.

The mac_projection test uses constant horizontal drift plus a manufactured discrete pressure gradient on a 20 × 25 × 30 m domain. Independent CPU checks measure the remaining divergence, recovered drift and wall flux. At 8³, 16³ and 32³ it took 8, 10 and 12 cycles. Peak divergence was below 7e-7/s. A uniform drift required zero cycles. These tests verify removal of the discrete gradient. Continuous spatial-order, isolated transfer-operator and nontrivial rotational-flow tests remain open.

## Anelastic projection and dry thermal comparison

GridLevel.inverseScaleHeight selects a normalized reference density exp(-z/H), with zero inverse scale height recovering uniform density. Pressure is a reduced kinematic pressure. Solve D(rho_face G p) = D(rho_face u*)/dt and subtract dt G p. Evaluate reference density at cell-center heights for horizontal faces and wall/interface heights for vertical faces. Rediscretize those coefficients at every multigrid level. Pressure retains its constant nullspace. The residual-based divergence diagnostic now reports divergence of normalized mass flux. The stratified manufactured-gradient test uses H=40 m across a 30 m high test box and independently checks the corrected fluxes.

Run thermal_compare for a deterministic 32³ dry thermal on a 2 × 2 × 3 km domain with periodic sides and impermeable free-slip walls. An initially motionless cosine-squared buoyancy anomaly of radius 300 m and peak acceleration 0.16 m/s² starts at 550 m. Advance staggered momentum with first-order upwind derivatives and explicit vertical buoyancy, project, then advect the buoyancy scalar with conservative donor-cell fluxes of rho u b divided by cell reference density. The experiment checks the advective CFL and the integral of rho b after every two-second step. It omits moisture, diffusion and environmental stability to isolate the mass constraint.

Compare buoyancy-weighted diagnostics interpolated to centroid height 650 m. For uniform density versus H=8 km, the first M2 run gave arrival times 70.223 and 70.012 s, horizontal RMS radii 145.551 and 146.060 m, mean vertical speeds 2.46534 and 2.46287 m/s, and RMS horizontal vorticity 0.0253193 and 0.0252140 /s. Horizontal vorticity is a roll-up proxy. The measured radius difference is much smaller than dx=62.5 m. First-order advection and this single resolution limit physical interpretation.

## First liquid-water sequence

Run `moist_thermal /var/tmp/cloudsim-501/moist-first` from the build directory. The standalone experiment uses a 64³ Boussinesq grid covering 2 × 2 × 2.4 km. Three overlapping smooth perturbations in moisture and temperature start the updraft. Advect total water and the conserved temperature-like scalar T' − (Lv/cp)ql with donor-cell fluxes. Solve ql = max(0,qt − qs(T',z)) at each step, with T' recovered from the conserved scalar and trial ql. Evaluate buoyancy against the unsaturated environment. This experiment starts with some condensed water; there is no continuous surface forcing, imposed shear, SGS model or density noise. Liquid masses assume constant air density 1 kg/m³.

The output includes two fixed cameras 90 degrees apart, frames every 10 s and a water budget CSV. At 160 s the liquid centroid reached 1016.5 m from 407.0 m and peak updraft reached 15.0 m/s. Both views show a smooth cap and a connected trailing body. Nested billows remain unresolved. The fixed lighting and optical controls are common to both cameras.

## Surface-fed cumulus adaptation

Run `moist_thermal OUTPUT --stormscapes`. The reference is Hädrich et al., *Stormscapes* (2020), Table 1, Figure 11, row “Cumulus → Cumulonimbus,” and the terrain heat and vapor boundary conditions in Eqs. 25–26. Figure 12 depicts a subsequent growth sequence. The table supplies transition parameters, not a downloadable initial volume. [Original paper](https://computationalsciences.org/publications/haedrich-2020-stormscapes/haedrich-2020-stormscapes.pdf#page=11)

| Control | Published | CloudSim |
|---|---:|---|
| Heat emitter and gain | 2.2 K, 1.5 | Same heat targets with map multiplier m=2 |
| Ground relative humidity and vapor gain | 0.54, 0.14 | Same values with CloudSim's saturation law |
| Perlin frequency and persistence | 0.15, 0.75 | Periodic gradient noise, five base periods across 2 km, four octaves, persistence 0.75. The physical wavelength is our choice. Independent heat and vapor seeds 42 and 73. |
| Grid and timestep | 128 × 48 × 128, 60 s | 64³ with z vertical, 2 × 2 × 2.4 km, CFL-limited timestep up to 1.5 s |
| Atmospheric background | 6.5 K/km, inversion at 8 km | Existing Boussinesq temperature-anomaly model with height-dependent saturation and no explicit lapse-rate/inversion profile |

Initialize unsaturated air at rest with 54% RH throughout. Relax the lowest layer toward the mapped temperature and vapor targets on an 8 s timescale. Accumulate the actual water exchanged, including vapor removed by relaxation. Compare the domain water budget to initial water plus this exchange. CloudSim retains float32 MAC velocities, periodic sides, free-slip walls, multigrid projection, first-order momentum transport and limited scalar transport. It omits precipitation, imposed wind, explicit viscosity and vorticity confinement. Render the resulting liquid water directly in Metal. These differences prevent a quantitative replication of the paper.

Diagnostics sample every 20 simulated seconds. Base and top are extrema of cell-center heights where liquid exceeds 0.01 g/kg. Zero indicates no qualifying cell. The mean cloud updraft uses liquid-mass weights on those same cells. Each CSV slice is an x–z transect through the y row containing the domain's peak vertical face velocity. It can change position between frames. The bubble control uses the same 64³ discretization and renderer, with its original 83% RH profile, three initial perturbations and no boundary replenishment. Thus this compares two scene setups, not a one-factor sensitivity experiment.

For full-domain viewing, append `--wide` after the scene option. In the surface case the first recorded condensate occurs at 420 s. At 600 s the thresholded cloud spans 994–2006 m, peak w is 13.81 m/s, and the liquid-weighted in-cloud w is 6.48 m/s. Budget error including boundary exchange stays below 6e-8 relative to the initial water inventory. The earlier bubble case contains liquid at initialization; comparisons at bubble time 160 s and surface time 580 s align approximately by time since first sampled condensate. Sampling introduces up to 20 s of onset uncertainty. In the surface case the 2 km horizontally periodic tile is rendered once; formations crossing a tile edge are visibly cut at the volume boundary.

## Crown-following experiment

Run `moist_thermal OUTPUT --crown-steady` and `moist_thermal OUTPUT --crown-pulsed` in separate directories. Both start with one 370 m radius moist perturbation centered at 490 m. Three localized heat and vapor sources are centered at 300 m altitude, each 175 m horizontally from the parent axis and separated by 120 degrees. Each uses the same 200 m radius cosine-squared falloff. Their peak mean rates are 0.055 K/s and 0.00010 kg/kg/s. These are deliberately imposed near-cloud sources for a mechanism test, distinct from the Stormscapes surface boundary. Neither scene adds detail to rendered density.

The steady control holds each rate constant. The pulsed variant multiplies each by 1 + 0.95 cos(2πt/75 s + phase), staggering the three phases equally. Each source receives the same integrated dose in both runs over three complete periods. Each source also emits a passive scalar with the same temporal modulation. Its units are equivalent source exposure in seconds. Tracer at the crown demonstrates transport from that source; it cannot identify an individual pulse or prove that the source caused a particular lobe.

Sample every 5 s. Use the liquid-weighted mean height of cloudy cells within 225 m of the highest qualifying cell to translate the camera vertically. Cloud threshold is 0.01 g/kg. Horizontal framing, scale, illumination and viewing angles remain fixed. The camera follows vertical motion only; if disconnected clouds overtake the parent, the highest-cell diagnostic requires visual inspection. The CSV reports the crown's twice-RMS horizontal radius and liquid-weighted tracer means. Check proximity to the impermeable lid before drawing morphology conclusions.

## SCMS workshop reproduction attempt

The ICMW 2021 isolated congestus protocol supplies the 15:45 UTC Florida sounding from 22 July 1995 and an independent SCALE-SDM three-hour cloud-top series. The file in scenes/scms/sounding.txt is the public Lasher-Trapp sounding (SHA-256 0c03f9dbda13e2dce4e1cbf7bd0721c0af0e8cb4fbee780f1e3d1bb29a56d57a). The driver sorts the single out-of-order pair of heights, interpolates the unsmoothed measurements, converts specific humidity from g/kg, and integrates hydrostatic Exner pressure from the supplied surface pressure. [Case protocol, sounding and reference output](https://s-shima-lab.sakura.ne.jp/en/projects/icmw2021-congestus)

Build target scms_case. Run `scms_case scenes/scms/sounding.txt OUTPUT 40` for 250 m, or use 80 for 125 m. Both grids cover 10 × 10 × 8 km and start at rest. The 50 m workshop configuration requires 200 × 200 × 160 cells. The two executed resolutions are coarser. Use seed 19950722, independent bounded uniform perturbations in theta and specific humidity below 1 km. Random draws are per cell, so resolutions have different realizations. Apply the specified uniform kinematic heat and vapor fluxes for 3600 s and switch to the 1.7 km Gaussian of triple peak strength for 7200 s. Apply u*=0.28 m/s bottom drag with a limiter that prevents reversal in one update. Horizontal boundaries are periodic and the lid is free-slip.

CloudSim retains Boussinesq dynamics, first-order staggered momentum advection and limited scalar fluxes. It transports total specific water and approximate liquid-water potential temperature. Reversible isobaric saturation adjustment uses local hydrostatic pressure, liquid saturation vapor pressure and constant Lv/cp. It omits bin microphysics, CCN, sedimentation, rain and SGS closure. This setup tests bulk cloud dynamics only. One realization per grid gives a sensitivity comparison. Use a threshold of 0.01 g/kg to report cloudy cell-center heights. Log at 120 s and sample the y=5 km liquid-water and vertical-velocity transect at 600 s. Peak w is cell centered. The near-threshold specific-humidity versus dry mixing-ratio distinction and approximate thermodynamics contribute to discrepancies.

The comparison script uses the published SCALE-SDM cloud-top plot, calibrated from its axis ticks. Reference heights are approximate; a few pixels around steep transitions can shift a reading by tens of meters. Absolute clock comparisons retain differences in condensation onset. The workshop hydrometeor image at 5400 s supplies an independent central-plane outline, with no numerical w field in that image. [Reference time series](https://drive.google.com/drive/folders/1WnGMzDLgHYY7BvQgc5pbgC67kxwRlMW3) · [Reference central sections](https://drive.google.com/drive/folders/1Mu0tD6Ek83f3BknUT8KtNMm5TBpuNWv4)

## LMU shallow-cumulus state handoff

Source: Fabian Jakub and Philipp Gregor (2022), [UCLA-LES shallow cumulus dataset with 3D cloud output data](https://doi.org/10.57970/5d0k9-q2n86), CC BY 4.0. We subset the 9000 s state using validated HTTP Content-Range reads. Archive observations at 9010, 9030 and 9060 s enter only the evaluation and the choice of a growing camera region. The simulation uses the entire 6.4 km periodic horizontal extent. Its 50 m horizontal cells average native 25 m cells. Face winds use the original face coordinate and transverse averaging. Linear interpolation maps physical heights to 192 vertical cells (28.26 m spacing) from ground to the native rigid lid. Ambient pressure, density and thermodynamic reference profiles are diagnosed from the initial state. The anelastic projection uses an exponential fit to the archived base-state density, H=11.03 km. CloudSim uses first-order momentum and limited scalar transport. The 60 s forecast omits ongoing surface, radiation, SGS and precipitation terms. Peak archived rain at initialization is 4.21e-8 kg/kg.

The archive field q is labeled g/kg in its HDF attributes, but values of 0.0035–0.0108 and the repository inventory indicate kg/kg. Divide the water mixing ratio by 1+r to obtain specific water, where r is total-water mixing ratio. Initialize from archived liquid-water potential temperature and diagnose liquid by CloudSim's reversible saturation closure using horizontal-mean pressure. Remap reference liquid directly, including the later snapshots, and compare on the common grid in mixing-ratio units. The liquid mass proxy and L1 error weight each cell by archived base-state density. Relative L1 is sum(rho abs(model-reference))/sum(rho reference); it can exceed one. Intersection over union uses a 1e-5 kg/kg threshold. The 2 km render crop uses the greatest 800 m box-mean increase in liquid path over the archived minute; full-domain metrics do not use this selection.

Reproduce with Python + h5py, numpy, scipy, matplotlib and Pillow. With the prepared output directory as DIR, run scenes/lmu/subset.py DIR time xt xm yt ym zt zm dn0 u0 v0 l p q r t u v w, then scenes/lmu/prepare.py DIR, the native lmu_continue DIR executable and scenes/lmu/compare.py DIR. All frames use the same view and lighting. At initialization the closure retains 94.43% of reference liquid; after 60 s the liquid-mass ratio is 0.9357, cloud-mask IoU 0.7731 and relative L1 0.2163 (static persistence 1.0143). This tests short-term continuation of one shallow cloud scene.

## Fixed-camera contour feedback shot

The trial uses the broad upper outline of the central cloud in reference/cloud.webp. Ten hand-picked points on a 500 × 281 preview span the ascending left shoulder and extended right crown. An orthographic camera looks along the y axis. The frame spans 4.8 km horizontally and 0.60 to 3.30 km vertically. The target height falls off elliptically in depth to a common 1.1 km base. Neither branch uses prescribed cloud density or vorticity confinement.

Both branches begin with the same unsaturated, moist warm perturbation and surface forcing. The feedback branch samples the highest cell above a liquid threshold of 0.00001 in each target column. Its signed height error drives an integral-limited adjustment to heating where diagnosed liquid increased, and a positive height deficit supplies vapor around the current top. The surface exchange and added vapor both enter the water budget. The heating proxy includes advected liquid changes. This prototype uses locally chosen gains and omits the geometric-potential force and relative growth-rate vapor allocation of the Dobashi paper. The hydrostatically balanced background buoyancy is subtracted before projection.

Build storm_crown, then run it twice with the same output directory followed by shot-off and shot-on. Run scenes/contour/compare.py with that directory to overlay the trace and measure projected upper-boundary error. The diagnostic thresholds the rendered red channel 15 counts above the sky and assigns missing cloud columns to the frame bottom. It measures image agreement at a fixed exposure.

## Free convection from a heated surface patch

The free-64 and free-128 modes of storm_crown use a 2.56 km cube with 40 m and 20 m cells respectively. Start at rest with horizontally uniform, unsaturated air. Potential temperature increases from 289 K with slopes of 1, 5, and 13 K/km in successive layers bounded by 900 and 1800 m. Total water starts at the lesser of 10.2 g/kg and 90% of the local saturation mixing ratio. The smooth, slightly asymmetric surface patch has Gaussian horizontal scales of 460 and 340 m. The source supplies surface potential-temperature and moisture fluxes with peaks of 0.32 K m/s and 0.00012 kg/kg m/s. Divide by the first-cell thickness to obtain cell tendencies. These values define a procedural graphics case.

Momentum uses shared dual-cell fluxes with monotonized-central reconstruction and a directional half-step predictor. Both prognostic scalars use the same limiter on the cell grid. MAC projection enforces incompressibility. The strain-rate Smagorinsky closure uses Cs = 0.17, symmetric viscous stress, and turbulent Prandtl/Schmidt number 0.7 for the scalars. Saturation adjustment diagnoses liquid water and latent warming. Parcel buoyancy includes vapor and suspended liquid. The lateral boundaries are periodic with impermeable free-slip top and bottom. Each 20 s output checks the total-water budget against imposed surface input and records projected liquid, cloud top at 0.01 g/kg, peak updraft and peak liquid. Run scenes/free/compare.py on the common output directory to compare the grids.

### Capping-layer sensitivity and air-origin tracer

The free-capped run repeats free-128 with a 7 K increase in environmental potential temperature distributed linearly over 1150–1350 m and retained above it. The absolute initial total-water profile, ground fluxes, grid and pressure profile match free-128. Relative humidity therefore decreases in the warmed layer. A passive scalar initially equals one above 1150 m and zero below. It travels with the same advection and SGS diffusion as total water. Its mean in cloudy cells within 240 m of the instantaneous summit measures how much upper-layer air reaches the crown. Separately record six-neighbor cloud-edge and interior means, vertical speed and buoyancy. This tracer measures air origin and includes numerical mixing. It does not give an instantaneous entrainment rate. Run scenes/free/capping.py on the common output directory to compare projected crown width and evolution. The last four minutes extend beyond the original control.

The free-capped-eddies variant adds seven deterministic velocity modes once at initialization. A discrete curl on MAC edges gives a divergence-free wind, tapered between the surface and 1450 m. The two capped runs share all thermodynamic fields and ground fluxes. This breaks symmetry through moving air at several scales. It supplies no subsequent stirring and adds no structure to the cloud-water diagnostic.

### Successive ground thermals

The free-pulsed case shares the free-capped-eddies initialization and dynamics. Three broad overlapping parts of the same ground patch receive sinusoidal flux modulations spaced by one third of a 240 s period. Subtracting the heat-weighted mean of each phase coefficient preserves the domain-integrated flux at each time. The original moisture flux is proportional to heat. Each cell recovers its original forcing when averaged over a full cycle. Peak local modulation is 95%. No forcing acts directly on the cloud. The phase period, locations and amplitude are graphics-case choices.

Run scenes/free/billows.py on the common output directory for the side-by-side unlit sequence. The silhouette diagnostic counts projected summits within 240 m of the top with at least 60 m prominence and 100 m separation after one-cell Gaussian smoothing. A peak count measures projected relief, not three-dimensional turbulent turnover.

### Crown-flow diagnostic

The free-pulsed-flow mode replays free-pulsed. For the final step before each output from 900 through 960 seconds, store cell-centered MAC velocity, horizontal pressure-projection velocity increment divided by step duration, liquid, buoyancy and upper-layer tracer. An auxiliary scalar pass transports the pre-step diagnosed liquid with the same projected velocity, limiter and SGS diffusion as the prognostic scalars. Its difference from the post-step saturation-adjusted liquid, divided by the timestep, estimates net phase change relative to passive transport. This includes nonlinear mixing and discretization effects. The auxiliary field never feeds back into the solver.

Run scenes/free/crown_flow.py on the replay directory for 3-D regional means and vertical slices. The two neighborhoods use the 920 s silhouette peak positions and a liquid-weighted depth center. The clear-side shell extends up to 60 m outside the cloud mask, restricted to the same altitude band and half-domain as its lobe. The 20 m mesh limits what can be inferred about thin entrainment layers. Radial velocity is relative to the sampled lobe center, not a moving-interface entrainment velocity.

### Offset ground feeder

The free-shoulder case repeats free-pulsed-flow through 500 s, then transfers up to 45% of its heat and moisture flux to a 150 m standard-deviation Gaussian centered at x = 1490 m and y = 1190 m. A squared-sine envelope peaks at 650 s and ends at 800 s. The patch is normalized against the original integrated ground flux. This changes the local forcing history without adding energy or water to the total source. The 20 m mesh, capped sounding and seeded winds match the original run. The location and timing are test choices based on the observed right shoulder.

Run scenes/free/shoulder.py on the common run directory. Evaluate both runs in the same two 180 m radius crown neighborhoods from 1190 to 1370 m. A separate diagnostic at 1250 m tests whether cloudy, condensing updraft patches on opposite sides of the crown are disconnected. It requires vertical velocity above 1 m/s, net condensation above 0.1 g/kg/min, at least eight face-connected horizontal cells per patch, and centroids at least 200 m apart. Fixed-height and fixed-position measurements can miss a tilted or translating turret.

### Passive liquid replay

free-passive follows free-pulsed-flow from clear air. Two auxiliary cloud-liquid fields follow the same scalar advection and SGS diffusion. After transport, each takes the equilibrium value immediately for condensation and retains exp(-dt/tau) of any liquid in excess of equilibrium. The trial evaporation times are 10 and 40 seconds. These liquid fields are excluded from the prognostic water, latent-heat, and momentum updates. Run scenes/free/passive.py on the replay directory to verify the four archived 3-D flow slabs against the original, compare fixed slices, and measure the distance of excess cloudy cells from the equilibrium mask. The visual diagnostic isolates the transport and persistence of liquid in the existing circulation.

### Moving pyro-style source

The free-pyro mode uses the free-pulsed heat and moisture footprint with three overlapping phases on a 240 s cycle. Starting at 500 s, the pyroLift kernel adds vertical momentum to interior MAC faces below 320 m before pressure projection. The acceleration is 0.09 m/s² times the positive excess of normalized local heat flux above 0.45, tapered by sin²(pi z / 320 m). This is a graphics-source parameter choice. The source never acts at crown height. Run scenes/free/billows.py OUTPUT pyro to compare both time series in a fixed crop.

### Initialized bank resolution pair

The bank-20m and bank-10m modes sample the same six ellipsoids, environmental profiles and localized shoulder anomaly on 128³ and 256³ MAC grids spanning 2.56 km. Each starts at rest and evolves for 150 s. Save projected liquid every 5 s and full horizontal slabs from 500 to 2200 m every 15 s. Run scenes/free/bank_resolution.py on the common output root for native-resolution lighting, front and side skyline measurements at common 20 m sampling, and native-grid height-map peak locations. Both peak analyses smooth at 20 m and use a 30 m prominence threshold. Surface peak locations are restricted to the original shoulder neighborhood. The fine pressure solve uses iterative defect correction when a pressure cycle series approaches the float32 pressure floor.

### Initial turbulence in the buoyant shoulder

The bank-turbulent run repeats bank-10m with a single localized velocity perturbation at initialization. The discrete curl of a sum of seven vector-potential modes produces divergence-free face velocities. A Gaussian envelope centered at (1520, 1200, 1200) m with widths (310, 280, 230) m spans the buoyant shoulder and nearby clear air. The mode mix is deterministic and is allowed to decay or grow freely. This tests one realization of preexisting eddies. Use scenes/free/bank_resolution.py OUTPUT turbulence for matched lighting and the same summit tests used in the resolution comparison. The surface test requires a 30 m saddle after smoothing over 20 m.

### Art-directed cumulus prototype

The separate `cumulo` executable follows the modeling progression in Hasegawa et al., *I Love It When A Cloud Comes Together*. Its three spherical-cell displacement fields, numerical settings and shoulder animation are project choices. At 8 m spacing, a 256 × 200 × 216 grid stores distance and inherited puff amplitude together. Each layer evaluates noise near the nearest estimated surface point, attenuates displacement in the previous layer's valleys, and reinitializes distance with eight Godunov pseudo-time steps. The characteristic lengths are 310, 135 and 56 m. Three backward steps through a vector field soften the final density edge on the grid. The camera, illumination and noise seeds stay fixed across frames. The shoulder lifts and expands along an authored curve that also lifts its displacement coordinates locally.

Run `cumulo OUTPUT_DIRECTORY` from a CMake build, then `python scenes/cumulo/preview.py OUTPUT_DIRECTORY` with Pillow. The executable produces 25 HDR frames, their PPM previews and four intermediate volumes rendered at the middle pose. The wide shot uses the project's approximate volume lighting. The sketch leaves its production noise, advection parameters and multiple-scattering implementation unspecified.

For the independent rim study, add `--independent` to the executable invocation. The common shoulder eases to an early resting pose. At each frame a short horizontal probe locates the coarse right rim. The second displacement layer blends a swelling rounded volume into that rim, and the third adds a smaller volume above its crest late in the shot. Both use the same downstream edge treatment as the rest of the cloud. Run `python scenes/cumulo/compare.py ORIGINAL_DIRECTORY INDEPENDENT_DIRECTORY` to assemble synchronized views from the original and variant frames.

The `--nested` shot keeps the early shoulder pose as a common starting point and restores the central lift with a localized velocity field. Two additional fields carry material upward and outward from beneath the right rim and then lift the new crest. Six backward integration steps per field sample the coarse displaced level set and its inherited puff-amplitude field together. The mid-sized puff amplitude increases at staggered times across the upper surface. A fourth 34 m displacement finishes the exposed crests. These are authored velocity and amplitude fields. The method supplies no pressure, entrainment or fluid transport solve. For a matched comparison pass the archived independent-rim directory, the nested directory and both display titles to `scenes/cumulo/compare.py`.

With `--valley`, the nested shot gains one local deformation after its final modeled displacement. A height-weighted probe tracks the exposed saddle. Sixteen backward integration steps carry the existing density boundary up and outward along an elliptical arc, with early expansion and later local rotation. The central crown still follows the nested shot. The wide camera is fixed, so the probe targets the saddle in this composition.

The `--tips` variant uses a shorter 66 by 78 m arc with an additional 0.32 radians of rotation. Motion tapers across the inner flank of the shoulder to protect the central crown. Two overlapping flow fields sit on its moving leading edge. The first begins partway through the rise and the second follows on the outer face. Both backtrace expansion and outward motion through existing material using a smooth spatial falloff. A local distance-gradient correction keeps the density transition from stretching with the lip. Compare this mode against the archived `--valley` frames at the same camera and frame numbers.


### Moist shoulder comparison

Run `cumulo OUTPUT_DIRECTORY --moist` alongside `--feedback`. Both use a 96³ MAC grid at 16 m, the same starting circulation, a pressure projection and 25 velocity snapshots over 72 seconds. The initial liquid mixing ratio is the cloud fraction times 1 g/kg. Clear air starts at 83% relative humidity. In cloudy cells the temperature is chosen to match the control's starting buoyancy including liquid loading and the vapor contribution.

The moist mode transports total water and liquid potential temperature anomaly. The existing saturation adjustment solves for equilibrium liquid after each transport step. A 1 g/kg increase in liquid releases 2.49 K of latent heating at fixed liquid potential temperature. Evaporation cools by the same factor. The updated buoyancy feeds the next momentum step. This is a simplified local saturation profile without precipitation or ice.

The render uses the same 8 m backtraced surface as the control. Condensation adds the resolved liquid excess over the passive cloud tracer. Evaporation scales the amount remaining in the advected surface. The simulated shoulder tapers into the animated central crown. `water.csv` records grid sums and accumulated phase changes against separately advected liquid. `liquid-tops.f32` contains 25 × 96 × 96 float32 heights in metres at a 0.1 g/kg threshold, with zero for clear columns, ordered by frame, y and x.

### Moist shoulder transport and lighting study

Run `cumulo ROOT/MODE --MODE` for each of baseline16, limited16, limited8
and seeded16, substituting an actual path for ROOT and the mode name in both
places. Use separate output folders. Each run writes 31 samples at 5 s
intervals. For each folder run `liquid_render ROOT/MODE 0 18` to render
the native liquid fields. From the project root run
`python3 scenes/cumulo/study.py ROOT` with Pillow and
`python3 scenes/cumulo/metrics.py ROOT` with NumPy and SciPy.

The MAC domain spans 1536 m per side from (640, 0, 320) m. The 96³ mesh
averages 2³ initial coverage samples per cell from the 192³ source.
The 16 m control uses thermalMomentum and thermalScalar. The limited variants
use the existing free-convection kernels with monotonized central slopes,
a directional Courant correction and explicit Smagorinsky stress
(Cs = 0.17, scalar diffusivity = eddy viscosity / 0.7). The timestep cap
is 0.5 dx divided by the sum of component speed maxima plus 0.5 m/s.
Projection precedes scalar transport and moist adjustment. At 192 cells
and above the pressure solve applies periodic defect correction to reduce
single-precision residuals. The seeded variant adds 18 windowed waves at
three wavelengths (~393, 196 and 98 m) before the initial projection.
Vertical perturbations also vary buoyancy and the saturated initial state.
This is one realization and changes the available buoyancy.

Compare liquid-I.f32 (x fastest, kg/kg) before the artistic crown composite.
The hybrid retains a coarse history and different framing. Its source
domain ends at 1728 m. Use only the first 75 s of the hybrid and the first
90 s of native liquid for comparison. Cloud reaches the top cell of the
simulation between 100 and 120 s. Subsequent frames test numerical stability.
The summit diagnostic smooths the top of the 0.1 g/kg liquid field at
16 m sigma, then looks for shoulder maxima above 1200 m separated by
a 32 m saddle drop. It misses lateral folds and smaller protuberances.

The optional cubic-grid lighting pass uses private Metal buffers for
half-cell transmission, reduced beam illumination, source and angular
mean, plus a 3D texture for the final indirect term. Twelve source iterations
each sweep six axial and eight diagonal directions with equal weights.
Reduced extinction is 0.30 times the camera extinction and the feedback
factor is 0.98. The camera uses the original direct term with a 1.23
artistic gain on the new indirect field in place of the three extra
phase-function lobes. This approximation can leave angular bands and
has no absolute radiometric calibration. Camera, density scale and
tone mapping are shared across lighting variants.

### Overlapping buoyancy pulses at 8 m

The pulse runs use the same initial liquid, velocity and thermodynamics
as limited8. Four overlapping Gaussian masks are multiplied by initial
cloud coverage. The radii below are the distances where the weight is
1/e. The same limited scalar transport and turbulent mixing carry the
masks before and during their respective pulses. Each active mask adds
a vertical acceleration before momentum transport and projection, with
weight peak times sin²(pi (t − start) / duration), sampled at midstep.
Moist adjustment replaces this forcing with diagnostic buoyancy at the
end of each step. The pulses are an imposed force, with no direct water
or heat source. The final part of each simulation evolves freely.

| Mode | Radii (m) | Starts (s) | Durations (s) | Peaks (m/s²) |
| --- | --- | --- | --- | --- |
| stagger8 | 68, 64, 56, 48 | 0, 12, 24, 36 | 36, 34, 32, 28 | .36, .40, .44, .48 |
| together8 | same | all at 0 | same | same |
| split8 | 58, 54, 56, 40 | 0, 9, 18, 30 | 36, 34, 34, 28 | .46, .48, .48, .52 |

Only the stagger8 versus together8 pair isolates timing. The split8
variant also changes centers, widths and strengths. Pulse locations are
in Shoulder.hpp. Use separate folders under ROOT for all modes.
Run the following from the repository with the build directory on PATH.
The existing limited8 folder must contain the first 19 rendered frames.

```sh
for mode in stagger8 together8 split8
do
    cumulo "$ROOT/$mode" "--$mode"
    liquid_render "$ROOT/$mode" 0 18
done
python3 scenes/cumulo/pulse_study.py "$ROOT"
```

These modes skip the procedural overlay and stop at 90 s. The script
checks the initial liquid against limited8, verifies the water budget
and projection, exports front, side and scattering comparisons, and
writes measurements.csv under pulse-study. The 16 m saddle test is
supplementary to the 32 m test and uses the same spatial smoothing.

### Static particle cloud model

The cloud_model executable has a native generator and a point import mode.
Both build a fresh volume on Metal. Neither reads a reference density grid.
Build with CLOUD_VDB=ON for OpenVDB output, or OFF for the PFM and PPM
renders alone. The static study is independent of the atmospheric solver.

```sh
cmake -S . -B /tmp/cloud-model-build -DCMAKE_BUILD_TYPE=Release -DCLOUD_VDB=ON
cmake --build /tmp/cloud-model-build --target cloud_model
/tmp/cloud-model-build/cloud_model --generate /var/tmp/cloudsim-501/hip-study/generated
/tmp/cloud-model-build/cloud_model /var/tmp/cloudsim-501/hip-study/points.json /var/tmp/cloudsim-501/hip-study/native-points
```

The JSON array holds [x, y, z, radius] in Y-up scene coordinates, with
optional trailing attributes ignored. The study used the 487 points
after flatten1. The independent mode places an authored bank and four
tower guides, then attaches child spheres through three generations
with a reproducible random sequence. It has no Houdini dependency.

The first kernel computes signed union depth directly from the spheres.
A second clips the base and perturbs the edge with warped multiscale
value noise. The last kernel maps depth to a dense shell with a softer
interior, backtraces through anisotropic noise to form low wisps and
takes the maximum. These functions approximate the visual roles of the
Houdini nodes. Density profiles are folded into the depth mapping.
Wisps use a prescribed drift. No fluid velocity or time evolution is
computed. The study samples 480 × 224 × 256 voxels at 0.1 spacing from
(-21, -5, -11) and clips geometry outside that fixed box. Three FP32
shared buffers use 315 MiB together. Camera 11 matches the imported
Solaris camera and sun direction. The Metal renders use the same
lighting for both native outputs and the reference VDB.

### Native growth study

Use `cloud_model --keyframes OUTPUT` for five poses or
`cloud_model --animate OUTPUT` for all 61. Run
`python3 scenes/cumulo/growth.py OUTPUT` after the full render for
15 fps movies and looping previews (NumPy, Pillow and FFmpeg on PATH).
Both branches use the same sphere field, view 12, light and display curve.
The camera is raised and pulled back to allow headroom. The grid is
480 × 288 × 256 at 0.1 spacing. Animation does not export VDBs per frame.

In the loaded H20 scene, varying secondary shape iterations from 0 to
3 yielded 141, 303, 397 and 487 points with maximum radii 2.00, 2.48,
3.07 and 3.18. Cloud Shape From Line distributes copies from new points,
displaces along normals and reduces the point cloud. Mountain is an
Attribute Noise network. Its static displacement averaged 1.60 units,
leaving radii unchanged. These measurements motivated the separate
position and shape controls. Neither Houdini nor its points are used at
runtime.

Motion.hpp retains the native bank and tower hierarchy. Children share
their tower guide's rise and partial rotation. A smooth low-frequency
displacement in initial coordinates moves nearby points together.
New spheres start inside moving parents, grow, and turn outwards.
Birth times and guide paths are authored. This is procedural animation.
In the moving pass a 120 × 72 × 64 RGBA16F texture holds a weighted
inverse deformation from current particle positions to rest positions.
Overlapping spheres contribute in proportion to exp2(2.65 times depth)
and a smooth birth weight. Radius correction is
limited to control stretching. Model.metal samples all upper surface
noise in the resulting coordinates. Below height 2 the base stays fixed,
with a transition to full motion at height 4. The lower wisp pass
retains its original static noise. The inverse map can still stretch
or shear near merging lobes.

### Density profile and growth wedge

All four new animation modes use the native particle bank and simplex noise.
The matched comparison is --branch versus --profile. Both call the same
particle pose function with wedge index 0 and use the same lens, light,
volume resolution and wisp composite. The study uses the existing Metal
renderer and a fixed display curve for all movies.

The first pass maps clipped sphere depth into a unit-density rim and
a 0.5 interior. Density transitions linearly at depths 0.25 to 0.5
with a short antialias ramp at the outer boundary. The billow offset
backtraces this profile along the unperturbed normal, falling back to
the analytic shell where an intersection could pull from outside.
After displacement, density below 0.1 seeds a new distance field.
Fourteen first-order Eikonal iterations run on a half-resolution
240 × 144 × 128 grid in two FP16 buffers. Trilinear interpolation
feeds a second linear ramp at depths 0.8 to 1.6 toward 0.5, preserving
the noisy outer shell. This approximates the Houdini profile settings.
It uses a grid distance estimate in place of remeshing the noisy surface.
One extra full FP32 grid and two half-resolution buffers cost 151.875 MiB.

| Mode | Difference from previous row |
| ---- | ---- |
| --profile | Original --branch motion, two-pass density |
| --roll | Counter-rotation on the five central guides and inherited orbital motion for daughters |
| --bank | Slower central lift and three independently timed groups across the bank, including new shoulder puffs |
| --fork | Two additional generations on selected moving lobes and reduced displacement on the upper cloud |

For --fork, the noise reduction ramps in with growth. The maximum
reduction is 24% for bulk billow displacement around its mean and 42%
for the local detail amplitude. The low wisps remain unchanged. Roll
is authored in the camera-facing plane, not a resolved fluid vortex.
Appending -keys to a new mode produces five frames.

```sh
for name in profile roll bank fork
do
    cloud_model "--$name" "$STUDY/$name"
done
python3 scenes/cumulo/wedge.py "$PREVIOUS_BRANCH" "$STUDY" density
python3 scenes/cumulo/wedge.py "$PREVIOUS_BRANCH" "$STUDY"
```

STUDY is the new output directory and PREVIOUS_BRANCH is the existing
61-frame --branch directory. The preview tool requires Pillow, NumPy
and FFmpeg. All four wedge panels must start with the same displayed frame.

## Medium-scale noise and material coordinates

The Houdini scene starts with a union of particle spheres. Its billowy
subnet selects simplex, takes the maximum of two samples, and has Worley
detail disabled. It feeds four successively smaller deformations back
into the surface. The native Dual trial approximates that construction.
It uses a different hash, a 3D coordinate warp, a quadratic gain curve
and a transported depth field. It does not reproduce SideFX noise exactly.

For every native trial the initial inside-positive depth is the maximum
of radius minus Euclidean distance to each particle center, clipped at
the bottom plane. Each finer pass halves size and amplitude. The inward
normal is recomputed from the previous depth, which is sampled along
that normal. The step is limited near sphere intersections. This field
ceases to be an exact distance after warping. The original and final
depths drive the two density profiles, with the interior distance
rebuilt only for the final profile. A single sphere skips the base wisps.

| Trial | Surface offset | Size | Amplitude | Warp |
| --- | --- | ---: | ---: | ---: |
| Original | Previous simplex shader | — | — | — |
| Dual | Max of two filtered simplex sums | 1.8 | 1 | 0.42 |
| Euclidean | Inverted nearest-center distance | 1.8 | 1 | 0.42 |
| Chebyshev | Maximum axis distance, recentered and rescaled | 1.8 | 1 | 0.42 |
| Hybrid | Euclidean plus signed simplex detail | 1.8 | 1 | 0.42 |
| Caps | Squared Euclidean plus signed simplex detail | 1.8 | 1 | 0.42 |
| Broad | Caps | 2.6 | 1.25 | 0.32 |
| Tight | Caps | 1.25 | 0.85 | 0.32 |
| High warp | Caps | 1.8 | 1 | 0.90 |

The variations are not normalized for mass. Broad and Tight change
several parameters together. For a controlled texture-motion comparison
use Hybrid, World and Guides on the Crown tab. At frame 45 all three
use identical particle geometry and the same noise function. Hybrid
blends inverse transforms from all particles. World samples fixed space.
Guides blends translations of the original 33 bank and 15 tower guides
with weights exp2(-squaredDistance / 10). This reduces streaks but can
allow detail to slide over a rapidly rotating bud. The Motion tab
compares the previous C to Guides, changing both noise and coordinates.
Neither version simulates condensation or changes the guide trajectory.

### Reproduction

Build cloud_model with CMake. The following assumes the executable is on
PATH and the existing study contains points.json, vdbcombine1.pfm and
study-noise/sphere-final.pfm from Houdini. Run from the checkout root.

```sh
study=/var/tmp/cloudsim-501/hip-study
out="$study/study-noise"
mkdir -p "$out"
printf '[[2,7,1,5]]\n' > "$out/sphere.json"
cloud_model --noise-wedge "$out/sphere.json" "$out/sphere"
cloud_model --noise-wedge "$study/points.json" "$out/cloud"
cloud_model --noise-wedge bank "$out/bank"
cloud_model --bank "$out/baseline"
cloud_model --guides "$out/sequence"
python3 scenes/cumulo/viewer/pack.py "$out" "$out/baseline" reference/cloud.webp
sh scenes/cumulo/viewer/build.sh "$out"
```

The packer uses NumPy and Pillow, checks frame 45 against both wedge
images and embeds lossless PNGs. The Mac build uses Swift and WebKit.
It verifies the local signature, runs through each view and decodes
every image. Both Cloud Studies.app and Cloud Studies.html work offline.
The HTML file displays the cached wedge and motion. The native Mac app
also has a Live tab and compiles both bundled Metal shaders at runtime.

### Live Guides

The Live tab opens with cloud.webp on the left and the native hybrid at
frame 45 on the right. Scale, amplitude and warp start at 1.8, 1 and
0.42. Octaves selects one to six displacement passes (default four).
Simplex detail separately caps the signed noise sum at one to six octaves
(default six). Pure Euclidean and Chebyshev trials skip that sum. The
footprint filter attenuates subvoxel frequencies, so the last increments
can be invisible. Reset Guides restores the starting parameters.
Edits are local to the session and leave the exported frames unchanged.

Live.mm builds the sphere union and guide translations once. Edits reuse
the original depth and guide texture, recompute the displacement and two
profiles, then blit the density into a 3D texture for the existing Metal
ray marcher. Only the 960 by 540 image is read back. WebKit sends one
request at a time to a background queue and coalesces intervening changes.
The build check compares the starting image against the cached frame
within one 8-bit level, exercises every basis and control, and checks
recovery after rapid changes. Rebuild the app after changing shaders.

### Growth tab

Growth starts on the completed generation 5 pose with an orthographic
camera and directional side lighting. Use buttons 0 through 6 to step.
The left selector includes cloud.webp and, when supplied, the two local
screenshots. To embed the latter, pass a fourth argument to pack.py
after the photo, a directory containing day.png and rim.png. This study
uses "$out/references". Run build.sh after repacking.

Surface.hpp samples all previous spheres by area. It discards proposals
inside another sphere and projects the surviving anchors onto the smooth
union by bisection. The child center sits one minus the protrusion fraction
of its radius inward from the anchor. The opposite tip must be outside
the preceding union. Only the spacing check considers new siblings.
Metal evaluates the same ordered smooth maximum in spatial bins, applies
a density ramp at the voxel scale, and renders without noise or wisps.

Generation g uses nominal radius ratio^g times the root radius, with
independent bounded radius variation. Coverage scales proposed disk area
relative to surface area before rejection. Crest preference weights the
newest and older surfaces by 1+c and 1-c, respectively. Upward bias
favors upward-facing attachment directions. Blend width is a fraction of
the incoming sphere radius. Timing and sphere counts appear above the
controls. The app flags a partial shell at 24,000 spheres and stops before
nominal radii below 1% of the root. Changing parameters regenerates the
seeded population. Steps are construction stages, not simulation time.

### Scrubbing the recursive sphere

The parent index is recorded when the surface sampler accepts a child.
A separate seed-derived random stream assigns staggered births and
durations. Each child begins after its parent has started swelling and
finishes later. The clock compresses the hidden lead-in and gives more
of the slider range to the first visible caps.

Surface.hpp evaluates the seeded layout from scratch for each request.
It traverses parents before children. The current parent radius divided
by its target radius scales the child's local offset and radius. A cubic
smoothstep moves the center outward. For eased progress g, the radius
fraction is g times (1 + 0.32 times (1 − g)). This grows the radius slightly
ahead of the center. At completion the exact original ball is restored.
The spatial bins are rebuilt for moving centers. Camera framing uses
the final layout throughout playback.

The time slider covers 1,000 intervals and playback targets eight seconds
per run. Playback waits for each frame and caps the time advanced by one
update on slower devices. Seeking coalesces outstanding changes. The app
check exercises forward and reverse scrubbing, reset and play interruption.

## Generation 2 at 2 m

The **2 m comparison** opens on a common 43-sphere shape (Growth seed 8).
Scrub the 61 saved states with the time slider. Space toggles playback.
Front and Side share fixed world lighting, camera scale and exposure.
Crown height looks down on the same density boundary with 10 m contours.
The viewer never recomputes or interpolates dynamics when seeking.

| Run | After initialization | Displayed scalar |
| --- | --- | --- |
| A | Keep generations 0–2 fixed. Continue the seeded procedural clock through generations 3–4 over 60 s. | Normalized geometric coverage |
| B | Move buoyancy and a passive tracer with the pressure-projected velocity. | Tracer fraction |
| C | Transport total water and liquid-water potential temperature and recompute phase equilibrium and buoyancy. | Liquid water divided by 1 g/kg |

The root radius is 100 m at (256, 256, 192) m, Z up. The cube spans
512 m per side at 2 m spacing throughout. All three cases use the
same smooth union and 2.6 m wide boundary transition initially. B and C
use one connected air volume at rest. The full core has 0.65 K excess
plus the maximum of a set of Gaussian warm anomalies centered on the
children, with deterministic strengths 0.55–1.35 K. The temperature is
tapered by coverage. Saturation is 0.016 exp(−z/1500 + 0.06 ΔT) in kg/kg.
Air outside starts at 90% relative humidity. The initial liquid is
coverage times 1 g/kg. B starts with C's virtual buoyancy including water
loading. It advects that buoyancy as a scalar, so it has no phase changes.

The physical runs share MC-limited transport, Smagorinsky mixing, and
the multigrid MAC projection. Horizontal boundaries are periodic, top and
bottom impermeable. No prescribed velocity, continuing source, fine noise
or post-simulation geometry is applied. The clock uses a maximum 1 s
step, constrained by the sum of component speed maxima. A's clock is
an artistic comparison and does not add heat or momentum to B or C.
The single idealized case has no rain, ice or imposed wind. Grid spacing
alone does not establish convergence.

### Reproduce the 2 m comparison

Run from the repository root with the CMake build on PATH. Reserve about
13 GiB for full resolution snapshots. Python packaging uses NumPy, SciPy,
Pillow and ffmpeg. The viewer also needs the gallery inputs described above.

```sh
root=/var/tmp/cloudsim-501/g2-2m
study=/var/tmp/cloudsim-501/hip-study
out="$study/study-noise"
for name in A B C
do
    lobe_trial "$name" "$root" 60
    lobe_render "$root" "$name" 0 60
    python3 scenes/cumulo/lobes/compare.py "$root" "$name" 0 60
done
python3 scenes/cumulo/lobes/compare.py "$root" verify
python3 scenes/cumulo/lobes/measure.py "$root"
python3 scenes/cumulo/lobes/caps.py "$root"
python3 scenes/cumulo/viewer/pack.py "$out" "$study/profile-wedge/bank" reference/cloud.webp "$out/references" "$root/physics"
sh scenes/cumulo/viewer/build.sh "$out"
```

Fields are float32 in Z,Y,X order with X contiguous. Files 0 through 60
are native snapshots at integer seconds. In B and C, −1 is initial
buoyancy. C also writes a passive tracer every 5 s as 100 plus elapsed
seconds. Each view ray marches the full grid at one metre steps. A unit
scalar corresponds to extinction 0.20 per metre. The height view and
volume readout threshold the scalar at 0.5.

For morphology.csv, intersect each vertical column with the uppermost
threshold crossing. Descend this surface and record the height difference
from each summit to its connecting saddle with a higher summit. Counts
include the highest summit. This misses undercuts and cannot identify
individual parcels. Repeat at thresholds 0.25, 0.5 and 0.75 and drops
of 6, 10 and 16 m. For caps.csv, match the three initially prominent
summits by horizontal proximity every 5 s and measure a connected planar
section 10 m below each moving top. Diameter is that of a disk with the
same area. This measures widening of a feature, not parcel expansion.

### Observations from seed 8

All three initial scalar grids matched byte for byte and the two initial
buoyancy grids matched. The B and C runs took 243 and 255 steps. Maximum
relative tracer drift stayed below 5.5e-8, C total water drift below
1.4e-8, and the projection's peak divergence estimate below 1.5e-7 /s.
No measured threshold reached a wall.

At the middle threshold, the initial top was 345.6 m, reaching 354.1 m
in A, 399.3 m in B and 400.4 m in C. The left cap's area-equivalent
diameter grew from 43.2 m to 51.5 m in B and 49.7 m in C. The rear
summit's connecting saddle drop grew from 23.6 m to 59.7 and 61.0 m.
All three main caps remained separate above their respective saddles.

A post-run cross section through the inner shoulder at y = 247 m shows
a secondary summit near x = 245 m. Its prominence grew from about one
grid cell to 15.6 m in B and 16.9 m in C. At the other two thresholds
its final prominence spans 14.6–16.4 m in B and 16.5–17.3 m in C.
The initial substructure is marginally resolved. These runs support
amplification of existing features. They do not demonstrate spontaneous
formation of a full new generation or isolate a pressure-only effect.
Run `python3 scenes/cumulo/lobes/shoulder.py "$root"` to reproduce the
profile and its threshold sensitivity.
