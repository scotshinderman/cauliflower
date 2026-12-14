# One moist flow for a procedurally laid out cloud

## Closed experiment · December 13, 2026

We released the same two shoulders at 17.5 × 17.5 × 5 m spacing for 180 seconds. With an initial projected updraft, the higher crest rose from 950 m to 1,340 m. Diagnosed liquid mass reached 274,113 kg versus 161,459 kg for the passive tracer in that flow. The quiet release reached 1,070 m. Side projections at 50, 150 and 300 mg/m³ retained two main peaks at every five-second sample. The extra condensation did not create a distinct third head. The active case entered the inversion near the end, so its final shape may depend on the sounding and lid.

The isolated [experiment](hybrid/) uses the RF01 solver with surface forcing and radiative heating disabled. To reproduce it from the repository root, run `sh scenes/rf01/hybrid/run-hybrid.sh` with an empty output directory as an optional argument. The default is `/var/tmp/cloudsim-$(id -u)/hybrid`. Allow at least 7 GB. The app detects that directory beside the RF01 build on opening the renderer.

## Original test plan

 Start with two neighboring shoulders on the same bank. The shot succeeds if a new convex head grows from inside one shoulder, widens, changes its neighbor's outline and leaves a persistent cleft. A prettily lit still cannot establish this.

## Divide the work by scale

Use the Houdini-style layout to decide **where air is moist and where it rises**. Use one three-dimensional solve for the motion, mixing, condensation and shadowing of all the lobes. The crucial interaction is in the saddle between two lobes. They must share pressure and have access to the same dry environmental air.

| Candidate | What would happen | Role in a test |
| --- | --- | --- |
| Advect the finished procedural opacity | A passive field can stretch, mix and fade. It has no water or heat budget from which a new lobe can condense. | Cheap control using the same recorded velocity. |
| Run a solver inside each sphere | A shared boundary would need matching fluxes and pressure. Independent local domains would cut off the return circulation or count overlapping water twice. | Skip for the first test. Use per-sphere values only as inputs to a common field. |
| Use a developed RF01 volume as displacement | The stratocumulus deck contains preferentially vertical structure and a nearly flat inversion. Tiling or wrapping it over spheres bends gravity, duplicates features and creates seams. | Keep RF01 as a motion and lighting benchmark. |
| Initialize one cloud from a few broad guides | Entrainment, evaporation and buoyancy can change the visible boundary. The outline will drift. | Recommended first experiment. |

## Concrete connection to the existing code

1. **Layout.** Use the bank and two neighboring root clusters from `src/Particles.hpp` and one fixed pose from `src/Motion.hpp`. Keep the broad offsets, radii and overlap. Omit the little buds, procedural rolling and all noise displacements. Record the selected guide IDs and transform. Convert scene units to metres once. Houdini-style points are y-up, so map (x,y,z) to (x,−z,y) in the z-up simulation, including vectors. Sample at RF01 cell centers.
2. **Build a continuous initial state.** The `spheres` kernel in `shaders/Model.metal` takes the maximum of radius minus distance. Use this positive-inside field before `movingBillows`, `displace`, `rimProfile`, and `innerProfile`. Recompute in metres to avoid the existing distance floor. Smooth the union over two to three cells. Use normalized overlap weights for per-guide attributes and a bounded union mask for occupancy. Duplicating any identical guide must leave total water unchanged.
3. **Turn shape into thermodynamics.** Specify a target initial liquid profile increasing above cloud base, tapered at the edges. Condition it on the guide mask. Choose target virtual-temperature excesses for a rising core, a nearly neutral neighbor and a subsaturated exterior. At each height use pressure and the solver's own saturation relation to invert for temperature and total water. In saturated cells set total water to saturated vapor plus target liquid, allowing for virtual effects and liquid loading. In clear cells specify relative humidity below 100%. Convert to the stored θₗ−289 K and qₜ−9 g/kg. Diagnose liquid again and compare against the target before stepping. This avoids a burst of condensation caused by an inconsistent initial state.
4. **Start a shared circulation.** Begin with a quiet control. In the treatment give the active core a smooth mass-flux updraft with a broad compensating return outside both guides. Taper away from the lids, interpolate to the staggered faces and apply the existing anelastic projection. Measure the retained flow after projection. Initially supply no prescribed angular velocity. Do not overwrite the shell each frame.
5. **Let go.** First try an unforced release. Only if that dies before a head forms, use the root schedules from `Motion.hpp` to modulate heat and moisture in the lower third, with fixed integrated budgets and gradual shutoff. Leave the upper two thirds free. Track injected water and heat. Retain prognostic fields continuously between frames.
6. **Render.** Use diagnosed liquid mass density ρqₗ for the existing multiple-scattering renderer. Keep droplet radius, exposure, lighting and view constant across tests. Add a finite side-view camera and avoid repeated background towers from the current horizontally periodic ray sampler. Output LWP, w, qₗ, relative humidity and the same oblique and side views every 5 simulated seconds. The current archive has liquid only. A true restart needs all three face mass fluxes, θₗ, qₜ, the reference column, time and configuration.

## Do not transplant the RF01 sounding unchanged

The successful RF01 deck is capped near 840 m. It can demonstrate how lobes interact along a shallow rim. A tower reaching through that strong inversion would be a different experiment. For a first bank-scale test retain the 3.36 km footprint and 5 m vertical grid. At 17.5 m horizontal spacing, use 350–600 m diameter shoulders and judge features at least ten cells across. Start with a broad moist layer and separate the inversion from the highest guide by several hundred metres. Establish a hydrostatic reference column and verify an unperturbed atmosphere stays still. Disable the hard-coded RF01 radiation correction above the 8 g/kg surface for the tower test unless it is recalibrated for that sounding. A taller follow-up needs a higher lid, a tested upper damping layer and a consistent background sounding.

## Minimum comparison before adding detail

* **A.** Original procedural motion without fine noise, same starting guides and camera.
* **B.** Shared moist release with the neutral neighbor and active core, no prescribed velocity.
* **C.** Identical thermodynamics with the projected core and broad return circulation. Advect a passive copy of the initial liquid in C so the effect of condensation can be seen in the exact same flow.

Inspect the first 3–5 simulated minutes. Compare the motion of tracked crests and the depth of the intervening saddle at multiple liquid thresholds. Check for dry-air penetration, rising vapor becoming liquid, and outward flow near the leading rim. Check that the smaller lobe survives after the feed ends and is visible in orthogonal views. Reject detached flashes, near-rigid translation, periodic boundary interaction and apparent growth produced by changing exposure. Retest the best setup on a finer grid before treating the result as resolved. Add small procedural detail only after the motion works in the untextured volume.
