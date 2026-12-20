#include <metal_stdlib>
using namespace metal;
constexpr sampler linearVolume(coord::normalized, address::clamp_to_edge, filter::linear);
struct Settings {
    float4 corner, span, steps;
};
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
float sunDepth(texture3d<float> density, float3 p, float3 span, float3 sun, float step) {
    float end = interval(p, sun, span).y, tau = 0;
    for (float l = 0; l < end && tau < 440; l += step) {
        float dl = min(step, end - l);
        tau += 1.62 * dl * density.sample(linearVolume, (p + (l + .5f * dl) * sun) / span).r;
    }
    return tau;
}
float4 march(texture3d<float> density, float3 o, float3 d, float3 sun, constant Settings &s) {
    float3 span = s.span.xyz;
    float2 hit = interval(o, d, span);
    float T = 1;
    float3 L = 0;
    float altitude = min(o.y / 240.f, 1.f);
    float3 sky = mix(float3(.085, .108, .229), float3(.006, .028, .182), altitude);

    for (float t = hit.x; t < hit.y && T > .0001f; t += s.steps.x) {
        float ds = min(s.steps.x, hit.y - t);
        float3 p = o + (t + .5f * ds) * d;
        float sigma = 1.62 * density.sample(linearVolume, p / span).r;
        if (sigma <= 0)
            continue;
        float tau = sunDepth(density, p, span, sun, s.steps.y);
        float top = sunDepth(density, p, span, normalize(float3(.52, .83, .23)), s.steps.y * 2);
        float rim = sunDepth(density, p, span, normalize(float3(-.7, .15, .68)), s.steps.y * 2);
        float diffuse = .40f * exp(-tau * .009) + .35f * exp(-top * .014) + .25f * exp(-rim * .012);
        float3 diffuseFill = float3(.057, .062, .145) + float3(.054, .054, .085) * diffuse;
        float direct = 0, weight = 1, g = .877f, extinctionScale = 1;
        for (int k = 0; k < 4; ++k) {
            direct += weight * phase(dot(d, sun), g) * exp(-extinctionScale * tau);
            weight *= .8f;
            extinctionScale *= .28f;
            g *= .42f;
        }
        float tauSeg = sigma * ds;
        float alpha = tauSeg < .001f ? tauSeg * (1 - .5f * tauSeg) : 1 - exp(-tauSeg);
        L += T * alpha * (float3(2.69, 2.50, 1.93) * direct + diffuseFill);
        T *= exp(-sigma * ds);
    }
    float air = .03 + .55 * pow(1 - altitude, 2.f);
    return float4(mix(L + T * sky, sky, air), 1 - T);
}
kernel void probe(texture3d<float> density [[texture(0)]], device float4 *result [[buffer(0)]],
                  constant Settings &s [[buffer(1)]], constant float4 *rays [[buffer(2)]],
                  uint id [[thread_position_in_grid]]) {
    float3 o = rays[2 * id].xyz, d = rays[2 * id + 1].xyz;
    float4 pixel = march(density, o, d, float3(0, 0, 1), s);
    result[2 * id] = pixel;
    float2 hit = interval(o, d, s.span.xyz);
    result[2 * id + 1] =
        float4(hit.y > hit.x ? sunDepth(density, o + hit.x * d, s.span.xyz, d, s.steps.y) : 0);
}

kernel void render(texture3d<float> density [[texture(0)]], device float4 *pixels [[buffer(0)]],
                   constant Settings &s [[buffer(1)]], constant uint2 &size [[buffer(2)]],
                   constant uint &xOffset [[buffer(3)]], uint2 id [[thread_position_in_grid]]) {
    id.x += xOffset;
    if (any(id >= size))
        return;
    float2 xy = (float2(id) + .5f) / float2(size);
    float3 o = float3(xy.x, 1 - xy.y, 1.01) * s.span.xyz;
    float3 sun = normalize(float3(-.49, .86, -.04));
    pixels[id.x + size.x * id.y] = march(density, o, float3(0, 0, -1), sun, s);
}

// Position is in the original assembly frame. Two buoyant pulses have a rising
// core, radial outflow at the cap, and a slower descending ring around the edge.
// This prescribed velocity is for animation and does not solve fluid equations.
float3 pulse(float3 p, float3 center, float radius, float speed, float spread) {
    float3 q = (p - center) / radius;
    float r2 = dot(q.xz, q.xz);
    float y = q.y;
    float w = speed * exp(-r2 - .78f * y * y);
    float2 lateral = q.xz * w * (.87f * y + spread);
    return float3(lateral.x, w * (1 - .86f * r2), lateral.y);
}
float3 velocity(float3 p, float t) {
    float3 head = float3(-5 + 6 * t, 83 + 40 * t, -29 + 10 * t);
    float3 v = pulse(p, head, 49, 48, .29f);
    // Two unevenly timed sub-lobes keep the cap from rounding into a dome.
    float early = smoothstep(.0f, .34f, t);
    float late = smoothstep(.26f, .74f, t);
    v += pulse(p, head + float3(-17, 24 + 4 * t, 2), 19, early * 19, .35f);
    v += pulse(p, head + float3(21, 19, 10), 21, late * 25, .46f);
    v += pulse(p, head + float3(2, 11, 32), 18, late * 19, .32f);
    // Bias the crest toward the viewer.
    float3 q = (p - head) / 52;
    v += float3(5, -10 * q.z, 9 + 10 * q.y) * exp(-dot(q, q));
    // The shoulders lift briefly, then stall as the central cap passes them.
    float l = 1 - smoothstep(.08f, .49f, t);
    float3 a = (p - float3(-69, 75, -21)) / 42, b = (p - float3(71, 65, -38)) / 42;
    v += l * (float3(-6, 17, 3) * exp(-dot(a, a)) + float3(7, 11, 5) * exp(-dot(b, b)));
    // A delayed, shallower roll in the foreground. Keep the bottom anchored.
    float f = smoothstep(.06f, .52f, t);
    float3 front = float3(-14 + 8 * t, 33 + 18 * t, 76);
    v += pulse(p, front, 36, 31 * f, .28f);
    float3 u = (p - front) / 40;
    v += f * float3(8 * u.y, -8 * u.x, 7) * exp(-dot(u, u));
    return v * smoothstep(-45.f, 20.f, p.y);
}
// Store inverse displacement every four cells. Trace to the original density
// every frame so repeated resampling cannot erase the fine billows.
kernel void flow(texture3d<half, access::write> field [[texture(0)]],
                 constant float &time [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    float3 start = float3(-192, -120, -173) + float3(id) * 1.92f;
    float3 p = start;
    float dt = time / 16;
    for (int i = 0; i < 16; i++) {
        float t = time - i * dt;
        float3 mid = p - .5f * dt * velocity(p, t);
        p -= dt * velocity(mid, t - .5f * dt);
    }
    field.write(half4(half3(p - start), 0), id);
}
kernel void warp(texture3d<float> rest [[texture(0)]], texture3d<half> field [[texture(1)]],
                 texture3d<float, access::write> target [[texture(2)]],
                 uint3 id [[thread_position_in_grid]]) {
    constexpr sampler interp(coord::pixel, address::clamp_to_edge, filter::linear);
    constexpr sampler vacuum(coord::pixel, address::clamp_to_zero, filter::linear);
    float3 p = float3(id) + .5f;
    float3 delta = float3(field.sample(interp, p * .25f + .5f).xyz);
    float d = 0;
    if (all(delta == 0.f)) {
        if (id.y < 500)
            d = rest.read(id).x;
    } else {
        d = rest.sample(vacuum, p + delta / .48f).x;
    }
    target.write(float4(d), id);
}
