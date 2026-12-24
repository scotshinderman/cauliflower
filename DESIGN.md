# RF01 solver and shader design

All paths below are relative to [scenes/rf01](scenes/rf01). The CLI and live app share a single time integrator. The renderer reads completed density snapshots and has no role in advancing the model.

## Discretization

The horizontal grid is periodic. Both vertical lids block normal flow. Each cell holds liquid potential temperature relative to 289 K and total water relative to 9 g/kg. Positive faces store reference-density-weighted velocities. A fixed hydrostatic column supplies cell and face densities, pressure and Exner function.

Each adaptive step in `integrate.hpp` stops at the next requested output time if necessary. The timestep limit uses the maximum cellwise sum of absolute velocity components divided by their respective spacings. Default limits are CFL 0.55 and 4 s. Changing the output schedule can change the sequence of accepted timesteps.

Each of the three SSPRK stages in `sim.hpp` performs the following operations.

1. Diagnose liquid by saturation adjustment. Remove the horizontal mean of buoyancy at each height. Integrate optical depth above and below each cell for radiative heating.
2. Reconstruct upwind values for three velocities and two scalars with WENO-9. Average adjacent mass fluxes for the staggered momentum control volumes. At the lids extend tangential velocities and scalars constantly and set exterior normal velocity to zero.
3. Difference shared face fluxes, apply buoyancy, radiation, subsidence and surface forcing, then blend with the initial state using weights 0, 3/4 and 1/3.
4. Solve ∇·(ρ₀∇φ) = ∇·M and subtract ρ₀∇φ from the stage mass flux. Horizontal FFTs diagonalize the periodic differences. A tridiagonal solve handles each vertical column in Fourier space. The horizontal mean mode uses direct integration with a fixed pressure gauge.

## Metal resources

`engine.hpp` owns the command queue, pipelines, pressure scratch and reference column. `sim.hpp` keeps the initial state intact while two scratch states alternate. The projection takes the destination flux buffer explicitly. One command buffer covers all stages. CPU checks run after completion.

| Buffer | Layout per cell | Lifetime |
|---|---|---|
| m, m1, m2 | float4, xyz active | Initial and two stage mass fluxes |
| a, a1, a2 | float2 | Initial and two stage scalars |
| fx, fy, fz | packed_float3 and packed_float2 per direction | Reused across stages |
| b, heat | float2 and float | Buoyancy, liquid and heating |
| p, spec, c | float, float2, float | Projection scratch |

A face record occupies 20 bytes. Metal checks the stride at compile time. The three face arrays occupy about 158 MiB at 96² × 300 and 633 MiB at 192² × 300. Checkpoints store the original mass flux and scalar layouts, reference column and run settings. Scratch buffers are reconstructed.

## Shader assembly and checks

`generate.py` derives the WENO polynomial coefficients with rational arithmetic. The result is checked in as `face.metal`, and a test fails if it is out of date. `solver.metal` includes it with `pressure.metal`, `bomex.metal` and `flow.metal`. The build compiles each app's shaders into its `default.metallib` ([Shaders.cmake](cmake/Shaders.cmake)). The grid width, spacing and case are function constants, set from `physics.hpp` when a run creates its pipelines. One library therefore serves both grids and both cases.

`deck.metal` works on periodic RF01 density volumes. `DeckRenderer.mm` converts density to extinction, caches direct sunlight transmission, and accumulates multiple-scattering paths in batches. Rendering parameters affect the image only.

`RF01 solve` and `RF01 bomex` test projection, translation, scalar preservation and radiative flux balance before integration. With a PyCLES checkout at `~/dev/pycles` or `$PYCLES`, CMake also enables the interpolation comparison. The recording test exercises restart, corrupt checkpoint rejection and movie export. These are implementation checks. Long-run entrainment and turbulent statistics require separate physical validation.
