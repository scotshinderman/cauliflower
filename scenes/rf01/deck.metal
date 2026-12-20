#include <metal_stdlib>
using namespace metal;
struct Camera {
    float4 sun, forward, right, up, center;
    float4 box;  // lower and upper z, extinction majorant, horizontal view size
    uint4 image; // width, height, first sample, path count
    uint4 opts;
    float4 phase; // reduced scattering asymmetry, horizontal extent, vertical extent
};
// Normalize deck coordinates to the density texture while repeating horizontally.
constexpr sampler linear3(coord::normalized, address::repeat, filter::linear);
inline float3 uv(float3 p, constant Camera &c) {
    return p / c.phase.yyz;
}
inline float sigma(texture3d<float> extinction, float3 p, constant Camera &c) {
    if (p.z <= 0 || p.z >= c.phase.z)
        return 0;
    return extinction.sample(linear3, uv(p, c)).x;
}
// Optical depth for next-event estimation. Integrate periodically in x,y.
kernel void light(texture3d<float> extinction, texture3d<float, access::write> trans, constant Camera &c,
                  uint3 i [[thread_position_in_grid]]) {
    float3 p = (float3(i) + .5f) * c.phase.yyz /
               float3(extinction.get_width(), extinction.get_height(), extinction.get_depth());
    float tau = 0;
    if (p.z >= c.box.x - 6 && p.z < c.box.y) {
        float last = (c.box.y - p.z) / c.sun.z;
        for (float t = 0; t < last && tau < 20; t += 4) {
            float step = min(4.f, last - t);
            float3 q = p + (t + .5f * step) * c.sun.xyz;
            tau += sigma(extinction, q, c) * step;
        }
    }
    trans.write(float4(exp(-tau)), i);
}
inline float rand01(thread uint &state) {
    state = state * 747796405u + 2891336453u;
    uint x = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (float(((x >> 22u) ^ x) >> 9u) + .5f) / 8388608.f;
}
// The host supplies the delta-Eddington reduced asymmetry.
inline float hg(float mu, float g) {
    float k = 1 + g * g - 2 * g * mu;
    return (1 - g * g) / (4 * M_PI_F * k * sqrt(k));
}
inline float3 turn(float3 d, thread uint &s, float g) {
    float r = (1 - g * g) / (1 - g + 2 * g * rand01(s));
    float mu = abs(g) < 1e-5f ? 2 * rand01(s) - 1 : clamp((1 + g * g - r * r) / (2 * g), -1.f, 1.f);
    float3 x = normalize(cross(d, abs(d.z) < .98f ? float3(0, 0, 1) : float3(1, 0, 0)));
    float cosphi, sinphi = sincos(2 * M_PI_F * rand01(s), cosphi);
    return mu * d + sqrt(max(0.f, 1 - mu * mu)) * (cosphi * x + sinphi * cross(d, x));
}
// Backward random walk. Skip null collisions and sample the sun at every
// real collision. Escape rays terminate on skylight or a dark ocean boundary.
// Low perspective view with an ocean and a clear-sky boundary.
// Airlight attenuates distant silhouettes on the primary ray only.
inline float3 horizon(float mu) {
    float3 haze = float3(.38, .53, .72);
    if (mu < 0)
        return mix(haze, float3(.025, .068, .1), 1 - exp(35 * mu));
    return mix(haze, float3(.034, .135, .36), 1 - exp(-5 * mu));
}
kernel void paths(texture3d<float> extinction, texture3d<float> trans, device float4 *pixels,
                  constant Camera &c, uint2 i [[thread_position_in_grid]]) {
    uint idx = i.x + c.image.x * i.y;
    float3 sum = 0;
    for (uint a = 0; a < c.image.w; a++) {
        uint rng = idx * 9781u + (c.image.z + a) * 6271u + 1u;
        float2 q =
            (float2(i) + float2(rand01(rng), rand01(rng)) - .5f * float2(c.image.xy)) * c.box.w / c.image.x;
        float3 d = c.forward.xyz, p = c.center.xyz + c.right.xyz * q.x - c.up.xyz * q.y;
        float3 sky = 0;
        float range = 0;
        if (c.opts.y) {
            d = normalize(3000 * d + c.right.xyz * q.x - c.up.xyz * q.y);
            sky = horizon(d.z);
            p = c.center.xyz;
            if (c.box.z == 0 || (p.z < c.box.x && d.z <= 0) || (p.z > c.box.y && d.z >= 0)) {
                sum += sky;
                continue;
            }
            if (p.z < c.box.x || p.z > c.box.y) {
                range = ((p.z < c.box.x ? c.box.x : c.box.y) - p.z) / d.z;
                if (range > c.phase.w) {
                    sum += sky;
                    continue;
                }
                p += d * range;
            }
        } else
            p += d * ((c.box.y - p.z) / d.z);
        float weight = 1;
        uint b = 0;
        for (uint trial = 0; trial < 2048; trial++) {
            float step = -log(rand01(rng)) / c.box.z;
            p += d * step;
            if (c.opts.y && !b) {
                range += step;
                if (range > c.phase.w || p.z > c.box.y || p.z < c.box.x) {
                    sum += sky;
                    break;
                }
            }
            if (p.z > c.box.y || p.z < c.box.x) {
                float3 outside = p.z > c.box.y ? float3(.045, .09, .165) : float3(.008, .022, .047);
                if (c.opts.y)
                    outside = horizon(d.z);
                sum += weight * outside;
                break;
            }
            if (rand01(rng) * c.box.z >= sigma(extinction, p, c))
                continue;
            if (c.opts.y && !b) {
                weight = exp(-range / 14500.f);
                if (c.phase.w < 3000)
                    weight *= 1 - smoothstep(c.phase.w - 300, c.phase.w, range);
                sum += (1 - weight) * sky;
            }
            float beam = trans.sample(linear3, uv(p, c)).x;
            float3 sunColor = c.opts.y ? float3(10.2, 9.8, 9.1) : float3(5.2, 4.92, 4.35);
            sum += weight * sunColor * beam * hg(dot(d, c.sun.xyz), c.phase.x);
            if (++b >= c.opts.x)
                break;
            if (b >= 10) {
                constexpr float survive = .93f;
                if (rand01(rng) > survive)
                    break;
                weight /= survive;
            }
            d = turn(d, rng, c.phase.x);
        }
    }
    pixels[idx] = float4(sum, 0) + (c.image.z ? pixels[idx] : float4(0));
}
