#include <metal_stdlib>
using namespace metal;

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
                 constant float2 &params [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    float time = params.x;
    float3 start = float3(-192, -120, -173) + float3(id) * (params.y * 4);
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
        if (id.y < rest.get_height())
            d = rest.read(id).x;
    } else {
        d = rest.sample(vacuum, p + delta / (rest.get_width() == 800 ? .48f : .96f)).x;
    }
    target.write(float4(d), id);
}
