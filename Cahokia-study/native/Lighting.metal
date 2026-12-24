#include "Volume.metal"

// Optical depth uses the same 1.62 extinction scale as the primary ray.
inline float sunDepth(Density density, float3 p, float3 span, float3 sun, float step) {
    float end = interval(p, sun, span).y, tau = 0;
    for (float l = 0; l < end && tau < 440; l += step) {
        float dl = min(step, end - l);
        tau += 1.62 * dl * density.sample((p + (l + .5f * dl) * sun) / span);
    }
    return tau;
}

inline float4 march(Density density, float3 o, float3 d, float3 sun, constant Settings &s,
                    float screenY, bool orbit) {
    bool studio = s.corner.w == 4;
    float3 span = s.span.xyz;
    float2 hit = interval(o, d, span);
    float T = 1;
    float3 L = 0;
    // Keep the original arithmetic in each specialization to preserve pixel rounding.
    float altitude = orbit ? screenY : o.y / span.y;
    float3 sky = mix(float3(.085, .108, .229), float3(.006, .028, .182), altitude);

    for (float t = hit.x; t < hit.y && T > .0001f; t += s.steps.x) {
        float ds = min(s.steps.x, hit.y - t);
        float3 p = o + (t + .5f * ds) * d;
        float sigma = 1.62 * density.sample(p / span);
        if (sigma <= 0)
            continue;
        float tau = sunDepth(density, p, span, sun, s.steps.y);
        // Two sky visibility probes augment the directional sun.
        float top =
            sunDepth(density, p, span, normalize(float3(.52, .83, .23)), s.steps.y * 2);
        float rim =
            sunDepth(density, p, span, normalize(float3(-.7, .15, .68)), s.steps.y * 2);
        float diffuse = .40f * exp(-tau * .009) + .35f * exp(-top * .014) + .25f * exp(-rim * .012);
        float3 diffuseFill = float3(.057, .062, .145) + float3(.054, .054, .085) * diffuse;
        // Approximate successive scatter orders by reducing extinction and HG anisotropy.
        float direct = 0, weight = 1, g = cloudG, extinctionScale = 1;
        for (int k = 0; k < 4; ++k) {
            direct += weight * phase(dot(d, sun), g) * exp(-extinctionScale * tau);
            weight *= .8f;
            extinctionScale *= .28f;
            g *= .42f;
        }
        // Match the studio scene's sky at full visibility, preserving
        // the viewer's fractional occlusion response.
        if (studio)
            diffuseFill *= float3(.03, .07, .23) / float3(.111, .116, .23);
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
    float air = .03 + .55 * pow(1 - altitude, 2.f);
    return float4(mix(L + T * sky, sky, air), 1 - T);
}

kernel void render(texture3d<float> voxels [[texture(0)]], device const int *pages [[buffer(4)]],
                   device float4 *pixels [[buffer(0)]],
                   constant Settings &s [[buffer(1)]], constant uint2 &size [[buffer(2)]],
                   constant uint2 &origin [[buffer(3)]], uint2 id [[thread_position_in_grid]]) {
    id += origin;
    if (any(id >= size))
        return;
    Density density = {voxels, pages};
    float2 xy = (float2(id) + .5f) / float2(size);
    if (s.corner.w == 4) {
        float3 o, d;
        studioRay(xy, s.span.xyz, o, d);
        pixels[id.x + size.x * id.y] =
            march(density, o, d, normalize(s.sunDirection.xyz), s, 1 - xy.y, false);
        return;
    }
    float3 o = float3(xy.x, 1 - xy.y, 1.01) * s.span.xyz;
    if (s.steps.z >= 0) {
        float v = density.sample(float3(xy.x, 1 - xy.y, s.steps.z));
        pixels[id.x + size.x * id.y] = float4(float3(v / 2.2f), 1);
        return;
    }
    float3 sun = normalize(s.sunDirection.xyz);
    pixels[id.x + size.x * id.y] =
        march(density, o, float3(0, 0, -1), sun, s, 1 - xy.y, false);
}

// Keep fixed-view ray directions compile-time constant for reproducible previews.
kernel void orbitRender(texture3d<float> voxels [[texture(0)]],
                        device const int *pages [[buffer(4)]],
                        device float4 *pixels [[buffer(0)]], constant Settings &s [[buffer(1)]],
                        constant uint2 &size [[buffer(2)]], constant uint2 &origin [[buffer(3)]],
                        uint2 id [[thread_position_in_grid]]) {
    id += origin;
    if (any(id >= size))
        return;

    Density density = {voxels, pages};
    float2 xy = (float2(id) + .5f) / float2(size);
    float3 sun = normalize(s.sunDirection.xyz);
    float2 plane =
        (float2(xy.x, 1 - xy.y) - .5f - float2(s.right.w, s.up.w)) * s.span.xy / s.steps.w;
    float3 o = .5f * s.span.xyz + plane.x * s.right.xyz + plane.y * s.up.xyz +
               length(s.span.xyz) * s.eye.xyz;
    pixels[id.x + size.x * id.y] =
        march(density, o, -s.eye.xyz, sun, s, 1 - xy.y, true);
}
