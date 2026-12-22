#include <metal_stdlib>
using namespace metal;

#include "LightingSettings.h"

#ifdef CAHOKIA_MINUTE
constant bool extendedSky = false;
#else
constant bool extendedSky [[function_constant(0)]];
#endif
constant bool sparseDensity [[function_constant(1)]];

constant constexpr float cloudG = .877f;
constexpr sampler linearVolume(coord::normalized, address::clamp_to_edge, filter::linear);

// Ray-box entry and exit in world units, relative to the lower grid corner.
float2 interval(float3 o, float3 d, float3 span) {
    float2 t = float2(0, INFINITY);
    for (uint a = 0; a < 3; ++a) {
        if (abs(d[a]) < 1e-8f) {
            if (o[a] < 0 || o[a] > span[a])
                return float2(1, 0);
        } else {
            float p = -o[a] / d[a], q = (span[a] - o[a]) / d[a];
            t = float2(max(t.x, min(p, q)), min(t.y, max(p, q)));
        }
    }
    return t;
}
float phase(float mu, float g) {
    return (1 - g * g) / (4 * M_PI_F * pow(1 + g * g - 2 * g * mu, 1.5f));
}

float4 sampleDensity(texture3d<float> density, device const int *pages, float3 uv) {
    if (sparseDensity) {
        int3 cropPage = int3(lighting::startX + lighting::biasX, lighting::startY + lighting::biasY,
                             lighting::startZ + lighting::biasZ) /
                        lighting::brick;
        float3 cropSize = float3(lighting::cropX, lighting::cropY, lighting::cropZ);
        float3 p = clamp(uv * cropSize - .5f, 0.f, cropSize - 1.f) +
                   float3(cropPage * lighting::brick);
        int3 b = int3(p) / lighting::brick;
        int page = pages[(b.x * lighting::pagesY + b.y) * lighting::pagesZ + b.z] - 1;
        if (page < 0)
            return 0;
        uint id = uint(page);
        uint3 base = uint3(id % lighting::tilesAcross,
                           (id / lighting::tilesAcross) % lighting::tilesAcross,
                           id / lighting::tilesPerLayer) *
                     lighting::tile;
        float3 texel = float3(base) + (p - float3(b * lighting::brick)) + .5f;
        float3 atlasSize =
            float3(density.get_width(), density.get_height(), density.get_depth());
        return density.sample(linearVolume, texel / atlasSize);
    }
    return density.sample(linearVolume, uv);
}

// Optical depth uses the same 1.62 extinction scale as the primary ray.
float sunDepth(texture3d<float> density, device const int *pages, float3 p, float3 span,
               float3 sun, float step) {
    float end = interval(p, sun, span).y, tau = 0;
    for (float l = 0; l < end && tau < 440; l += step) {
        float dl = min(step, end - l);
        tau += 1.62 * dl *
               sampleDensity(density, pages, (p + (l + .5f * dl) * sun) / span).r;
    }
    return tau;
}

float4 march(texture3d<float> density, device const int *pages, float3 o, float3 d, float3 sun,
             constant Settings &s, float screenY, bool orbit) {
    bool studio = s.corner.w == 4;
    float3 span = s.span.xyz;
    float2 hit = interval(o, d, span);
    float T = 1;
    float3 L = 0;
    // Keep the original arithmetic in each specialization to preserve pixel rounding.
    float altitude = extendedSky ? min(o.y / 240.f, 1.f) : (orbit ? screenY : o.y / span.y);
    float3 sky = mix(float3(.085, .108, .229), float3(.006, .028, .182), altitude);

    for (float t = hit.x; t < hit.y && T > .0001f; t += s.steps.x) {
        float ds = min(s.steps.x, hit.y - t);
        float3 p = o + (t + .5f * ds) * d;
        float sigma = 1.62 * sampleDensity(density, pages, p / span).r;
        if (sigma <= 0)
            continue;
        float tau = sunDepth(density, pages, p, span, sun, s.steps.y);
        // Two sky visibility probes augment the directional sun.
        float top =
            sunDepth(density, pages, p, span, normalize(float3(.52, .83, .23)), s.steps.y * 2);
        float rim =
            sunDepth(density, pages, p, span, normalize(float3(-.7, .15, .68)), s.steps.y * 2);
        float diffuse = .40f * exp(-tau * .009) + .35f * exp(-top * .014) + .25f * exp(-rim * .012);
        float3 diffuseFill = float3(.057, .062, .145) + float3(.054, .054, .085) * diffuse;
        // Approximate successive scatter orders by reducing extinction and HG anisotropy.
        float direct = 0, weight = 1, g = cloudG, extinctionScale = 1;
        for (int k = 0; k < 4; ++k) {
            direct += weight * phase(dot(d, sun), g) * exp(-extinctionScale * tau);
            if (s.corner.w == 1)
                break;
            weight *= .8f;
            extinctionScale *= .28f;
            g *= .42f;
        }
        // Match the WDAS example's sky at full visibility, preserving
        // the viewer's fractional occlusion response.
        if (studio)
            diffuseFill *= float3(.03, .07, .23) / float3(.111, .116, .23);
        if (s.corner.w == 1 || s.corner.w == 2)
            diffuseFill = float3(0);
        float tauSeg = sigma * ds;
        float alpha = tauSeg < .001f ? tauSeg * (1 - .5f * tauSeg) : 1 - exp(-tauSeg);
        float3 irradiance = studio ? float3(2.6, 2.5, 2.3) : float3(2.69, 2.50, 1.93);
        irradiance *= s.sunColor.xyz;
        // The viewer tracer replaces only sunlight. Keep the same backdrop,
        // visibility probes, atmosphere and exposure as the preview.
        if (s.corner.w == 5) direct = 0;
        L += T * alpha * (irradiance * direct + diffuseFill);
        T *= exp(-sigma * ds);
    }
    if (studio)
        return float4(L + T * float3(.03, .07, .23), 1 - T);
    if (s.corner.w > 0 && s.corner.w != 5)
        return float4(L, 1 - T);
    float air = .03 + .55 * pow(1 - altitude, 2.f);
    return float4(mix(L + T * sky, sky, air), 1 - T);
}

float3 studioSun() { return normalize(float3(-.2717, .7660, .5826)); }
void studioRay(float2 xy, float3 span, thread float3 &o, thread float3 &d) {
    // WDAS perspective camera in the original VDB coordinate system.
    float3 eye = float3(648.064, -82.473, -63.856);
    float3 f = normalize(float3(6.021, 100.043, -43.679) - eye);
    float3 right = normalize(cross(f, float3(.273, .962, -.009)));
    float3 up = cross(right, f);
    d = normalize(f + tan(.5f * (54.43f * M_PI_F / 180.f)) *
                          ((2 * xy.x - 1) * right + (1 - 2 * xy.y) * (180.f / 333) * up));
    // Viewer axes are -Z,Y,X. Match sigma_t=4 by scaling world lengths.
    float3 delta = eye - float3(-24.5, 175.5, -103) * .416666667f;
    o = float3(-delta.z, delta.y, delta.x) * (4.f / 1.62f) + .5f * span;
    d = float3(-d.z, d.y, d.x);
}

kernel void render(texture3d<float> density [[texture(0)]], device const int *pages [[buffer(4)]],
                   device float4 *pixels [[buffer(0)]],
                   constant Settings &s [[buffer(1)]], constant uint2 &size [[buffer(2)]],
                   constant uint &xOffset [[buffer(3)]], uint2 id [[thread_position_in_grid]]) {
    id.x += xOffset;
    if (any(id >= size))
        return;
    float2 xy = (float2(id) + .5f) / float2(size);
    if (s.corner.w == 4) {
        float3 o, d;
        studioRay(xy, s.span.xyz, o, d);
        pixels[id.x + size.x * id.y] =
            march(density, pages, o, d, normalize(s.sunDirection.xyz), s, 1 - xy.y, false);
        return;
    }
    float3 o = float3(xy.x, 1 - xy.y, 1.01) * s.span.xyz;
    if (s.steps.z >= 0) {
        float v = sampleDensity(density, pages, float3(xy.x, 1 - xy.y, s.steps.z)).r;
        pixels[id.x + size.x * id.y] = float4(float3(v / 2.2f), 1);
        return;
    }
    float3 sun = normalize(s.sunDirection.xyz);
    pixels[id.x + size.x * id.y] =
        march(density, pages, o, float3(0, 0, -1), sun, s, 1 - xy.y, false);
}

// Keep fixed-view ray directions compile-time constant for reproducible previews.
kernel void orbitRender(texture3d<float> density [[texture(0)]],
                        device const int *pages [[buffer(4)]],
                        device float4 *pixels [[buffer(0)]], constant Settings &s [[buffer(1)]],
                        constant uint2 &size [[buffer(2)]], constant uint &xOffset [[buffer(3)]],
                        uint2 id [[thread_position_in_grid]]) {
    id.x += xOffset;
    if (any(id >= size))
        return;

    float2 xy = (float2(id) + .5f) / float2(size);
    float3 sun = normalize(s.sunDirection.xyz);
    float2 plane =
        (float2(xy.x, 1 - xy.y) - .5f - float2(s.right.w, s.up.w)) * s.span.xy / s.steps.w;
    float3 o = .5f * s.span.xyz + plane.x * s.right.xyz + plane.y * s.up.xyz +
               length(s.span.xyz) * s.eye.xyz;
    pixels[id.x + size.x * id.y] =
        march(density, pages, o, -s.eye.xyz, sun, s, 1 - xy.y, true);
}

#include "Scatter.metal"
