#include <metal_stdlib>
#include "shaderParams.h"
using namespace metal;

// ============================================================================
//  Congestus cumulus: raymarched volumetric cloud
//
//  Pipeline in one paragraph:
//    1. The cloud is a sphere (slightly flattened, flat base) whose surface is
//       displaced by stacked octaves of Worley "domes" -> bumps on bumps
//       (the cauliflower look).  The result is an approximate signed distance
//       field `sdf()` (negative inside).
//    2. A soft step on -sdf turns it into an extinction coefficient `sigma`.
//    3. We march a ray through it.  At each sample we estimate how much sun
//       reaches the point (short light march + multiple-scattering octave sum)
//       and how much sky light does (short march straight up), then
//       integrate scattered light front-to-back.
//
//  Units: "world units" = the cloud is roughly 1.7 wide (radius ~0.85).
// ============================================================================

// ----------------------------------------------------------------------------
//  Tunables
// ----------------------------------------------------------------------------

// --- Camera -----------------------------------------------------------------
// Focal length in "uv units" (uv.y spans -1..1).  Vertical FOV = 2*atan(1/f),
// so 1.7 -> about 61 degrees.
constant float kFocalLength   = 1.7f;
// Automatic orbit speed, radians per second.
constant float kOrbitSpeed    = 0.5f;

// --- Bounding volume --------------------------------------------------------
// Rays are only marched inside this sphere.  Must contain the whole displaced
// cloud: base radius 0.85 + total bump height (~0.3) + margin.
constant float kBoundRadius   = 1.5f;

// --- Base shape -------------------------------------------------------------
constant float  kSphereRadius = 0.85f;
// Non-uniform scale applied before taking length(): (x, y, z) = (1, .95, 1)
// squashes y very slightly.  Use y < 1 to make a taller cloud, > 1 flatter.
constant float3 kShapeScale   = float3(1.0f, 0.95f, 1.0f);
// Flat cloud base: material below this height is removed (cumulus bases are flat
// where air hits its condensation level).
constant float  kBaseHeight   = -0.6f;

// --- Bump hierarchy (Worley domes) -------------------------------------------
// First-octave noise frequency: cells are 1/1.7 ~ 0.6 wide, so a few big lobes
// span the sphere.
constant float  kBaseFrequency      = 1.7f;
// Each octave is this much finer...
constant float  kFrequencyGain      = 2.4f;
// ...and this much shorter.  Frequency*amplitude gain = 2.4*0.36 ~ 0.86 < 1,
// so big lobes dominate and fine detail rides on them.  Values near 1.0 give a
// uniform lumpy "mashed potato" look; much lower gives smooth blobs.
constant float  kAmplitudeGain      = 0.36f;
// Dome radius in cell units (distance to nearest feature point is F1).  A
// dome is the hemisphere sqrt(r^2 - F1^2); it is zero for F1 >= r, which is where
// cells meet.  F1 never exceeds ~0.87, so 0.72 leaves a rim of flat valley.
constant float  kDomeRadius         = 0.72f;
// Subtracted from the 0..1 dome height so displacement averages ~0 and the
// sphere keeps its size (tuned by eye).
constant float  kDomeBias           = 0.45f;
// Crease cutting: where F1 passes kCreaseStart..kDomeRadius (cell boundaries),
// push the surface inward by kCreaseDepth * octave amplitude, making sharp
// valleys between lobes instead of lobes merely overlapping.
constant float  kCreaseStart        = 0.5f;
constant float  kCreaseDepth        = 0.6f;
// Bump height scales with altitude: smoother near the base (0.5x), most
// cauliflowery near the top (1.1x), ramping over y = -0.5 .. 0.7.  Rising
// thermals bubble at the top.
constant float  kBumpAmpBottom      = 0.5f;
constant float  kBumpAmpTop         = 1.1f;
constant float  kBumpRampLow        = -0.5f;
constant float  kBumpRampHigh       = 0.7f;
// Per-octave rotation of the noise lattice (orthonormal) so grid axes of
// successive octaves don't line up and show repeating structure.
constant float3x3 kOctaveRotation = float3x3(float3( 0.0f,  0.8f,  0.6f),
                                             float3(-0.8f,  0.36f, -0.48f),
                                             float3(-0.6f, -0.48f,  0.64f));
// Arbitrary per-octave offset so octaves sample uncorrelated noise.
constant float3 kOctaveOffset       = float3(1.7f, 9.2f, 3.1f);

// --- Density ----------------------------------------------------------------
// Density rises 0 -> 1 over 1/kEdgeSharpness world units inside the surface.
// Higher = crisper, but must stay above ~2-3 march steps wide or it aliases.
constant float  kEdgeSharpness      = 16.0f;
// Below this extinction we skip the (expensive) lighting work.
constant float  kMinShadedDensity   = 0.02f;

// --- Ray march --------------------------------------------------------------
constant int    kMaxSteps           = 320;
// Fixed step size once inside/near the cloud (world units).
constant float  kStepSize           = 0.022f;
// Stop when less than this fraction of light still gets through.
constant float  kMinTransmittance   = 0.03f;
// Empty-space skipping: when the sdf says we are at least kSkipDistance
// outside the surface, leap forward by kSkipFactor*distance, clamped.  The sdf
// is NOT a true distance (its slope is >1 from stacked octaves), so the factor
// is conservative; larger values risk skipping thin bumps (speckle).
constant float  kSkipDistance       = 0.08f;
constant float  kSkipFactor         = 0.25f;
constant float  kSkipMinStep        = 0.03f;
constant float  kSkipMaxStep        = 0.1f;
// Interleaved-gradient-noise constants (Jimenez) for per-pixel start jitter,
// which converts stair-step banding into fine noise.
constant float  kIGN_Scale          = 52.9829189f;
constant float2 kIGN_Dir            = float2(0.06711056f, 0.00583715f);

// --- Light march (optical depth toward a light) -----------------------------
// Samples are spaced 0.03, 0.05, 0.09, ... growing by 1.7x: fine near the
// point (which sets small-scale crevice shadows), coarse far away.  Six
// samples reach ~1.0 world unit, about one cloud radius.
constant int    kLightSamples       = 6;
constant float  kLightFirstStep     = 0.03f;
constant float  kLightStepGrowth    = 1.7f;
// Noise octaves used when shading (cheaper than the primary ray).
constant int    kSunLightOctaves    = 4;
constant int    kSkyLightOctaves    = 2;

// --- Sun & multiple scattering ----------------------------------------------
constant float3 kSunColor           = float3(1.0f, 0.96f, 0.88f);  // slightly warm
constant float  kSunIntensity       = 2.6f;

// Wrenninge-style octave approximation of multiple scattering.  Order n
// (n = 0,1,2,3) contributes with
//   weight      a^n   (each bounce carries less energy)
//   extinction  b^n   (higher orders see less attenuation => light leaks deeper)
//   anisotropy  c^n   (each bounce is more isotropic)
// Here b is the per-order multiplier on optical depth (0.65: decays to
// 0.65, 0.42, 0.27 of tau).  Bigger b = darker interiors.
constant int    kScatterOrders      = 4;
constant float  kScatterAGain       = 0.45f;
constant float  kScatterBGain       = 0.65f;
constant float  kScatterCGain       = 0.5f;
// Phase function = mix of forward and backward Henyey-Greenstein lobes.
constant float  kForwardG           = 0.65f;   // strong forward scatter (silver lining)
constant float  kBackwardG          = -0.25f;  // mild back scatter
constant float  kBackwardWeight     = 0.25f;   // fraction of back lobe

// --- Sky light (ambient) ----------------------------------------------------
// Blue skylight, attenuated by cloud *above* the point (optical depth straight up).
constant float3 kSkyAmbientColor    = float3(0.22f, 0.4f, 0.9f);
constant float  kSkyAmbientStrength = 0.6f;
constant float  kSkyOcclusion       = 0.6f;    // exp(-tauUp * this)
// Small warm bounce from the ground, unoccluded.
constant float3 kGroundBounceColor  = float3(0.35f, 0.3f, 0.25f);
constant float  kGroundBounceStrength = 0.15f;

// --- Background sky ---------------------------------------------------------
constant float3 kSkyHorizon         = float3(0.12f, 0.3f, 0.9f);
constant float3 kSkyZenith          = float3(0.005f, 0.06f, 0.55f);
// <1 pushes the blue gradient toward the horizon.
constant float  kSkyGradientPower   = 0.4f;
constant float3 kSunGlowColor       = float3(1.0f, 0.85f, 0.6f);
constant float  kSunGlowSharpness   = 48.0f;   // exponent of cos(angle to sun)
constant float  kSunGlowStrength    = 0.35f;

// --- Output -----------------------------------------------------------------
constant float  kExposure           = 1.1f;    // tonemap: 1 - exp(-exposure*x)
constant float  kGamma              = 2.2f;

// --- Hash -------------------------------------------------------------------
constant float  kInvUInt32          = 2.3283064e-10f;  // 1 / 2^32 -> [0,1)

// ============================================================================
//  Noise
// ============================================================================

// PCG 3D integer hash (Jarzynski & Olano): 3 uints in, 3 well-mixed uints out.
uint3 pcg3(uint3 x)
{
    uint3 v = x * 1664525u + 1013904223u;
    v.x += v.y * v.z;  v.y += v.z * v.x;  v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z;  v.y += v.z * v.x;  v.z += v.x * v.y;
    return v;
}

// Worley / cellular noise, F1: distance to the nearest of one random feature
// point per unit lattice cell.  Checks the 3x3x3 neighbourhood, which is enough
// to guarantee the true nearest point.  Result is in cell units.
float worley(float3 p)
{
    float3 ip = floor(p);
    float3 fp = p - ip;          // position inside the cell, 0..1
    int3   ii = int3(ip);
    float  m  = 8.0f;            // squared distance; larger than any possible F1^2

    for (int k = -1; k <= 1; k++)
    for (int j = -1; j <= 1; j++)
    for (int i = -1; i <= 1; i++)
    {
        int3   cell = ii + int3(i, j, k);
        // Random feature point inside that cell, 0..1 (as_type reinterprets the
        // possibly-negative ints as uints for hashing).
        float3 o = float3(pcg3(as_type<uint3>(cell))) * kInvUInt32;
        // Vector from the sample point to the feature point.
        float3 r = float3(i, j, k) + o - fp;
        m = min(m, dot(r, r));
    }
    return sqrt(m);
}

// ============================================================================
//  Cloud shape
// ============================================================================

// Approximate signed distance (negative inside).  Not a true distance because
// of the displacement, so it is only used for density and conservative skipping.
float sdf(float3 p, int oct, constant CloudUniforms& u)
{
    // Base body: ellipsoid via scaled-space sphere.
    float d = length(p * kShapeScale) - kSphereRadius;

    // Largest-bump height at this altitude (smaller low down, larger up high).
    float a = u.bump * mix(kBumpAmpBottom, kBumpAmpTop,
                           smoothstep(kBumpRampLow, kBumpRampHigh, p.y));
    // Noise-space coordinate; scaling by frequency here, not per octave.
    float3 q = p * kBaseFrequency;

    for (int i = 0; i < oct; i++)
    {
        float w = worley(q);   // 0 at a feature point, ~0.87 at cell corners

        // Hemispherical dome profile, normalised: 1 at the feature point,
        // 0 where w reaches the dome radius.  sqrt(r^2 - w^2) is a sphere cap.
        float dome = sqrt(max(kDomeRadius * kDomeRadius - w * w, 0.0f)) / kDomeRadius;

        // Add the dome as an outward bump (d decreases = surface moves out).
        d -= a * (dome - kDomeBias);
        // Cut a crease at cell boundaries (d increases = material removed).
        d += a * kCreaseDepth * smoothstep(kCreaseStart, kDomeRadius, w);

        // Next octave: rotate, scale finer, shift; make bumps smaller.
        q = kOctaveRotation * q * kFrequencyGain + kOctaveOffset;
        a *= kAmplitudeGain;
    }

    // Flat base: intersect with the half-space above kBaseHeight.
    // (max of two SDFs = intersection; plane sdf is -(y - base).)
    return max(d, -(p.y - kBaseHeight));
}

// Extinction coefficient (opacity per world unit) at a point.
float sigma(float3 p, int oct, constant CloudUniforms& u)
{
    // Ramp density from 0 at the surface to 1 just inside, softly (smoothstep),
    // then scale by the global density.
    float inside = clamp(-sdf(p, oct, u) * kEdgeSharpness, 0.0f, 1.0f);
    return smoothstep(0.0f, 1.0f, inside) * u.dens;
}

// ============================================================================
//  Lighting helpers
// ============================================================================

// Optical depth (integral of sigma) from p along dir, using a few samples with
// growing spacing.  exp(-tau) is the fraction of light that survives the trip.
float tauAlong(float3 p, float3 dir, int oct, constant CloudUniforms& u)
{
    float tau = 0.0f;
    float t   = 0.0f;
    float h   = kLightFirstStep;
    for (int i = 0; i < kLightSamples; i++)
    {
        t   += h * 0.5f;                              // move to the segment midpoint
        tau += sigma(p + dir * t, oct, u) * h;        // midpoint rule
        t   += h * 0.5f;                              // finish the segment
        h   *= kLightStepGrowth;
    }
    return tau;
}

// Henyey-Greenstein phase function, normalised so its average over the sphere
// is 1 (the usual 1/(4 pi) is omitted; our light intensities absorb it).
// cosTheta = dot(ray direction, direction to light); g > 0 favours forward.
float hg(float cosTheta, float g)
{
    float g2 = g * g;
    return (1.0f - g2) / pow(1.0f + g2 - 2.0f * g * cosTheta, 1.5f);
}

// Background: blue vertical gradient plus a small glow around the sun.
float3 skyCol(float3 rd, float3 sun)
{
    float h = clamp(rd.y, 0.0f, 1.0f);
    float3 c = mix(kSkyHorizon, kSkyZenith, pow(h, kSkyGradientPower));
    c += kSunGlowColor * pow(max(dot(rd, sun), 0.0f), kSunGlowSharpness) * kSunGlowStrength;
    return c;
}

// ============================================================================
//  Kernel
// ============================================================================

kernel void congestus(
    texture2d<float, access::write> outTexture [[texture(0)]],
    constant CloudUniforms& u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= uint(u.res.x) || gid.y >= uint(u.res.y)) {
        return;
    }

    // ---- Camera ray --------------------------------------------------------
    float2 fc = float2(gid) + 0.5f;                       // pixel centre
    // Centered coords, y up, scaled so uv.y spans -1..1 (uv.x scales by aspect).
    float2 uv = (float2(fc.x, u.res.y - fc.y) * 2.0f - u.res) / u.res.y;

    float yaw   = u.cam.x + kOrbitSpeed * u.time;         // orbit around the Y axis
    float pitch = u.cam.y;
    float dist  = u.cam.z;
    // Spherical coordinates -> camera position, looking at the origin.
    float3 ro = dist * float3(cos(pitch) * sin(yaw),
                              sin(pitch),
                              cos(pitch) * cos(yaw));

    float3 fw = normalize(-ro);                           // forward
    float3 rt = normalize(cross(fw, float3(0.0f, 1.0f, 0.0f)));  // right
    float3 up = cross(rt, fw);                            // up
    float3 rd = normalize(uv.x * rt + uv.y * up + kFocalLength * fw);

    float3 sun = normalize(u.sun.xyz);
    int    oct = int(u.sun.w);
    float3 bg  = skyCol(rd, sun);

    // ---- Ray vs bounding sphere --------------------------------------------
    // Solve |ro + t*rd|^2 = R^2  ->  t = -b +- sqrt(b^2 - c).
    float b  = dot(ro, rd);
    float hh = b * b - (dot(ro, ro) - kBoundRadius * kBoundRadius);

    float3 col = float3(0.0f);   // accumulated in-scattered radiance
    float  T   = 1.0f;           // transmittance so far (1 = nothing absorbed)

    if (hh > 0.0f)
    {
        float sq = sqrt(hh);
        float t  = max(-b - sq, 0.0f);   // entry distance (clamp if inside)
        float t1 = -b + sq;              // exit distance

        // Per-pixel start offset of up to one step (interleaved gradient noise).
        float jit = fract(kIGN_Scale * fract(dot(fc, kIGN_Dir)));
        t += jit * kStepSize;

        // cos(angle between view ray and sun): phase function input.
        float cosT = dot(rd, sun);

        // Light octaves are capped by the primary octave count.
        int sunOct = min(kSunLightOctaves, oct);
        int skyOct = min(kSkyLightOctaves, oct);

        for (int n = 0; n < kMaxSteps; n++)
        {
            if (t > t1 || T < kMinTransmittance) {
                break;
            }

            float3 p = ro + rd * t;
            float  d = sdf(p, oct, u);

            // Empty-space skipping: far outside the surface there is nothing to
            // integrate, so leap forward by a fraction of the (approximate)
            // distance instead of taking a fixed step.
            if (d > kSkipDistance)
            {
                t += clamp(d * kSkipFactor, kSkipMinStep, kSkipMaxStep);
                continue;
            }

            // Extinction at this sample (same formula as sigma(), reusing d).
            float sg = smoothstep(0.0f, 1.0f,
                                  clamp(-d * kEdgeSharpness, 0.0f, 1.0f)) * u.dens;

            if (sg > kMinShadedDensity)
            {
                // -- Sun: how much light reaches p -----------------------------
                float tau = tauAlong(p, sun, sunOct, u);   // optical depth to the sun

                // Multiple scattering: sum a few "orders", each attenuated less
                // and scattered more isotropically than the last.
                float Ls = 0.0f;
                float a  = 1.0f;   // energy weight of this order
                float bb = 1.0f;   // optical-depth multiplier of this order
                float c  = 1.0f;   // anisotropy multiplier of this order
                for (int k = 0; k < kScatterOrders; k++)
                {
                    float ph = mix(hg(cosT, kForwardG  * c),
                                   hg(cosT, kBackwardG * c),
                                   kBackwardWeight);
                    Ls += a * ph * exp(-tau * bb);
                    a  *= kScatterAGain;
                    bb *= kScatterBGain;
                    c  *= kScatterCGain;
                }

                // -- Sky: ambient light from above, blocked by cloud overhead ---
                float tu = tauAlong(p, float3(0.0f, 1.0f, 0.0f), skyOct, u);
                float3 amb = kSkyAmbientColor * kSkyAmbientStrength
                                 * exp(-tu * kSkyOcclusion)
                           + kGroundBounceColor * kGroundBounceStrength;

                // Radiance scattered toward the camera at this sample.
                float3 S = kSunColor * kSunIntensity * Ls + amb;

                // Integrate over the step analytically (S, sigma held constant):
                //   in-scatter = S * (1 - exp(-sigma*dt)),
                // attenuated by transmittance so far.  Albedo is 1, so scattering
                // equals extinction and no energy is absorbed.
                float ex = exp(-sg * kStepSize);
                col += T * S * (1.0f - ex);
                T   *= ex;
            }
            t += kStepSize;
        }
    }

    // ---- Composite & output ------------------------------------------------
    float3 o = col + bg * T;                    // cloud over sky
    o = 1.0f - exp(-o * kExposure);             // simple exponential tonemap
    o = pow(o, float3(1.0f / kGamma));          // linear -> display gamma
    outTexture.write(float4(o, 1.0f), gid);
}
