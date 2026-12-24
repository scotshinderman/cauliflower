// One cloud on the atmospheric solver, fed from below or evolved from a given
// shape. Cells are cubic. Lengths are in metres and times in seconds.
#include "solver.metal"
#include "Minute.metal"

struct Tower {
    float dt, alpha, time;
    float lapse;    // Rise of environmental potential temperature, K/m.
    float humidity; // Relative humidity around the cloud.
    float warmth;   // Excess of the source over its surroundings, K.
    float radius, inflow;
    float gusts;    // Strength of the source turbulence, relative to the inflow.
    float heat;      // Extra buoyancy inside the cloud, as a warming in K.
    float expansion; // Volume created inside the cloud, 1/s.
    float updraft, stir; // Starting motion inside a given shape, m/s.
    float feed;          // Seconds to restore the base of a given shape, 0 for none.
    float base;          // Height of its cloud base.
};
constant float sourceTop = 120, spongeBase = 1500, spongeDepth = 200;

inline float saturation(float t, float p) {
    float e = 611.2f * exp(17.67f * (t - 273.15f) / (t - 29.65f));
    return 622.f * e / (p - e); // g/kg
}
inline float2 surroundings(float z, Level l, constant Tower &s) {
    float theta = 289 + s.lapse * z;
    return float2(theta - 289, s.humidity * saturation(theta * l.pi, l.p) - 9);
}
inline float cellHash(int3 p) {
    uint h = uint(p.x) * 73856093u ^ uint(p.y) * 19349663u ^ uint(p.z) * 83492791u;
    h = (h ^ (h >> 16)) * 0x7feb352du;
    h = (h ^ (h >> 15)) * 0x846ca68bu;
    return float((h ^ (h >> 16)) >> 8) / 8388608.f - 1;
}
inline float valueNoise(float3 p) {
    int3 c = int3(floor(p));
    float3 f = p - float3(c);
    f = f * f * (3 - 2 * f);
    float sum = 0;
    for (int n = 0; n < 8; n++) {
        int3 o = int3(n & 1, n >> 1 & 1, n >> 2);
        float3 w = mix(1 - f, f, float3(o));
        sum += w.x * w.y * w.z * cellHash(c + o);
    }
    return sum;
}
kernel void towerInit(device float4 *m, device float2 *a, constant Level *l, constant Tower &s,
                      uint i [[thread_position_in_grid]]) {
    m[i] = 0;
    a[i] = surroundings((i / H + .5f) * dz, l[i / H], s);
}
// Both artificial controls act on cloudy air and fade with height, like a
// column that cools as it rises.
inline float interior(float liquid, float z) {
    return smoothstep(0.f, 5e-4f, liquid) * exp(-z / 600);
}
// The lid is closed, so each layer's surroundings must give way by the volume
// its cloud gains. Remove the layer mean from the target.
kernel void towerSwell(device const float2 *b, constant Level *l, constant Tower &s, device float *swell,
                       uint k [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]]) {
    threadgroup float sums[128];
    float total = 0;
    for (int j = t; j < H; j += 128) {
        float value = s.expansion * l[k].rho * interior(b[k * H + j].y, (k + .5f) * dz);
        // A given shape swells in lobes that come and go over about a minute.
        if (value > 0 && s.inflow == 0) {
            float3 p = float3(j % N, j / N, k) * dx;
            float when = s.time / 60, n = floor(when);
            float lobe = mix(valueNoise(p / 110 + 41 * n), valueNoise(p / 110 + 41 * (n + 1)),
                             smoothstep(0.f, 1.f, when - n));
            value *= max(0.f, 1 + 3 * lobe);
            value *= smoothstep(s.base + 20, s.base + 140, p.z); // Keep the base flat.
        }
        swell[k * H + j] = value;
        total += value;
    }
    sums[t] = total;
    for (int n = 64; n; n /= 2) {
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (t < uint(n))
            sums[t] += sums[t + n];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup | mem_flags::mem_device);
    for (int j = t; j < H; j += 128)
        swell[k * H + j] -= sums[0] / H;
}
// A given shape stores its liquid (g/m³), then the same field smoothed. Solve
// for the state holding exactly that liquid, warmest in the thick core.
inline float2 formState(float2 form, float z, Level l, constant Tower &s) {
    float2 clear = surroundings(z, l, s);
    float ql = form.x * .001f / l.rho;
    if (form.y < 1e-6f && ql == 0)
        return clear;
    float around = (289 + clear.x) * (1 + .608f * (.009f + .001f * clear.y));
    float warm = around + s.warmth * form.y / (form.y + .25f);
    float rh = ql > 0 ? 1.f : s.humidity;
    float temperature = l.pi * warm, qt = 0;
    for (int i = 0; i < 12; i++) {
        float e = 611.2f * exp(17.67f * (temperature - 273.15f) / (temperature - 29.65f));
        float ratio = rh * .622f * e / (l.p - e);
        qt = (ratio + ql) / (1 + ratio);
        temperature = l.pi * warm / (1 + .608f * qt - 1.608f * ql);
    }
    return float2((temperature - 2433.5f * ql) / l.pi - 289, 1000 * qt - 9);
}
// Rising core with eddies of several sizes. Projection removes divergence.
inline float3 formMotion(float2 form, float3 p, constant Tower &s) {
    float inside = form.y / (form.y + .25f);
    float3 eddy = 0;
    float size = 210, weight = 1;
    for (int n = 0; n < 4; n++) {
        for (int c = 0; c < 3; c++)
            eddy[c] += weight * valueNoise(p / size + 37 * (3 * n + c + 1));
        size *= .5f;
        weight *= .55f;
    }
    return inside * (float3(0, 0, s.updraft) + s.stir * eddy);
}
inline float3 position(uint i) {
    return float3((float2(i % N, i / N % N) + .5f - .5f * N) * dx, (i / H + .5f) * dz);
}
kernel void formInit(device float4 *m, device float2 *a, constant Level *l, constant Tower &s,
                     device const float2 *form, uint i [[thread_position_in_grid]]) {
    float3 p = position(i);
    a[i] = formState(form[i], p.z, l[i / H], s);
    m[i] = float4(formMotion(form[i], p, s) * l[i / H].rho, 0);
    if (int(i / H) == Z - 1)
        m[i].z = 0;
}
// Hold only the lowest part of the shape near its starting state and motion.
kernel void formFeed(device const float4 *m, device const float2 *a, constant Level *l, constant Tower &s,
                     device const float2 *form, device float *rx, device float *ry, device float *rz,
                     device float2 *ra, uint i [[thread_position_in_grid]]) {
    float3 p = position(i);
    float rate = (1 - smoothstep(s.base + 60, s.base + 200, p.z)) * form[i].y / (form[i].y + .1f) / s.feed;
    if (rate <= 0)
        return;
    // Let the pattern drift upward so the feed never repeats one frozen shape.
    float3 v = formMotion(form[i], p - float3(0, 0, max(s.updraft, .5f) * s.time), s);
    float3 dm = rate * (v * l[i / H].rho - m[i].xyz);
    rx[i] += dm.x;
    ry[i] += dm.y;
    rz[i] += dm.z;
    ra[i] += rate * (formState(form[i], p.z, l[i / H], s) - a[i]);
}
inline Flux towerFace(device const float4 *m, device const float2 *a, constant Level *l, int i, int axis) {
    float speed = m[i][axis];
    float3 v;
    for (int f = 0; f < 3; f++)
        v[f] = upwindFlux9(m, a, l, i, axis, f, .5f * (speed + m[neighbor(i, f, 1)][axis]));
    Flux result;
    result.v = v;
    result.a = float2(upwindFlux9(m, a, l, i, axis, THETA_L, speed),
                      upwindFlux9(m, a, l, i, axis, TOTAL_WATER, speed));
    return result;
}
// Recomputes each face twice to avoid storing 60 bytes of flux per cell.
kernel void towerRates(device const float4 *m, device const float2 *a, constant Level *l,
                       device const float2 *b, device float *rx, device float *ry, device float *rz,
                       device float2 *ra, constant Tower &s, uint i [[thread_position_in_grid]]) {
    int k = i / H;
    float3 dm = 0;
    float2 da = 0;
    for (int axis = 0; axis < 3; axis++)
        for (int side = 0; side < 2; side++) {
            if (axis == 2 && (side ? k == 0 : k == Z - 1))
                continue;
            Flux f = towerFace(m, a, l, side ? neighbor(i, axis, -1) : int(i), axis);
            float scale = (side ? 1.f : -1.f) / dx;
            dm += scale * float3(f.v);
            da += scale * float2(f.a);
        }
    // Swelling adds volume, so it must not dilute what the air carries.
    float gain = divM(m, i);
    da = (da + gain * a[i]) / l[k].rho;
    dm += gain * m[i].xyz / float3(l[k].rho, l[k].rho, l[k].upper);
    dm.z += .5f * l[k].upper * (b[i].x + b[neighbor(i, 2, 1)].x);
    dm.z += l[k].upper * 9.81f / 289 * s.heat * interior(b[i].y, (k + .5f) * dz);

    float3 p = float3((float2(i % N, i / N % N) + .5f - .5f * N) * dx, (k + .5f) * dz);
    if (s.inflow > 0 && p.z < sourceTop) {
        // Uneven warm, moist air. The pattern drifts up at the inflow speed so
        // the source keeps changing at the rate the flow carries it away.
        float3 q = p + float3(0, 0, 1000 - s.inflow * s.time);
        float n = .65f * valueNoise(q / 95) + .35f * valueNoise(q / 41 + 17);
        float edge = s.radius * (1 + .22f * valueNoise(q / 130 + 31));
        float mask = 1 - smoothstep(edge - 25, edge + 25, length(p.xy));
        mask *= 1 - smoothstep(.6f * sourceTop, sourceTop, p.z);
        float2 warm = surroundings(p.z, l[k], s);
        warm.x += s.warmth * (1 + .5f * n);
        // Just saturated at the top of the source, so cloud base sits there.
        int cap = int(sourceTop / dz);
        warm.y = saturation((289 + s.warmth) * l[cap].pi, l[cap].p) - 9;
        float rate = mask / 8;
        da += rate * (warm - a[i]);
        dm.z += rate * (l[k].upper * s.inflow * (1 + s.gusts * n) - m[i].z);
        // Updrafts arrive turbulent. The projection removes any divergence.
        float2 swirl = float2(valueNoise(q / 75 + 53) + .6f * valueNoise(q / 34 + 71),
                              valueNoise(q / 75 + 97) + .6f * valueNoise(q / 34 + 113));
        dm.xy += rate * (l[k].rho * s.inflow * s.gusts * swirl - m[i].xy);
    }
    float damp = .2f * smoothstep(spongeBase, spongeBase + spongeDepth, p.z);
    dm -= damp * m[i].xyz;
    da -= damp * (a[i] - surroundings(p.z, l[k], s));
    rx[i] = dm.x;
    ry[i] = dm.y;
    rz[i] = dm.z;
    ra[i] = da;
}
kernel void towerEvolve(device const float4 *m0, device const float2 *a0, device float4 *m,
                        device float2 *a, device const float *rx, device const float *ry,
                        device const float *rz, device const float2 *ra, constant Tower &s,
                        uint i [[thread_position_in_grid]]) {
    float4 v = s.alpha == 0 ? m0[i] : m[i];
    float2 q = s.alpha == 0 ? a0[i] : a[i];
    m[i] = mix(v + s.dt * float4(rx[i], ry[i], rz[i], 0), m0[i], s.alpha);
    if (int(i / H) == Z - 1)
        m[i].z = 0;
    a[i] = mix(q + s.dt * ra[i], a0[i], s.alpha);
}

// Direct view of the simulated liquid. No shape or noise is added.
constexpr sampler fogSampler(coord::normalized, address::clamp_to_zero, filter::linear);
constant float3 sunward = float3(-.5494f, -.4995f, .6698f);
constant float extinction = .1f; // Per metre at 1 g/m³ (10-15 micron drops).
kernel void towerFog(device const float2 *b, constant Level *l,
                     texture3d<float, access::write> fog [[texture(0)]],
                     uint3 p [[thread_position_in_grid]]) {
    uint i = (p.z * N + p.y) * N + p.x;
    fog.write(float4(extinction * 1000 * b[i].y * l[p.z].rho), p);
}
inline float towerDepth(texture3d<float> fog, float3 p, float3 d, float reach) {
    float3 size = float3(N, N, Z) * dx;
    float sum = 0, ds = 1.5f * dx;
    for (float t = ds; t < reach && sum < 200; t += ds) {
        float3 u = (p + t * d) / size;
        if (any(u < 0) || any(u > 1))
            break;
        sum += ds * fog.sample(fogSampler, u).r;
    }
    return sum;
}
kernel void towerShade(texture3d<float> fog [[texture(0)]],
                       texture3d<float, access::write> light [[texture(1)]],
                       uint3 id [[thread_position_in_grid]]) {
    float3 p = (float3(id) + .5f) * dx;
    // Skip cells far from any cloud. Their light is never seen.
    float near = fog.sample(fogSampler, p / (float3(N, N, Z) * dx)).r;
    for (int n = 0; n < 6 && near == 0; n++) {
        float3 o = 0;
        o[n / 2] = n & 1 ? 2 : -2;
        near = fog.sample(fogSampler, (p + o * dx) / (float3(N, N, Z) * dx)).r;
    }
    if (near == 0) {
        light.write(float4(0), id);
        return;
    }
    float sky = 0;
    const float3 up[] = {float3(0, 0, 1), float3(.8f, 0, .6f), float3(-.4f, .69f, .6f),
                         float3(-.4f, -.69f, .6f), float3(0, -.98f, .2f)};
    for (auto d : up)
        sky += exp(-.12f * towerDepth(fog, p, d, 500)) / 5;
    light.write(float4(towerDepth(fog, p, sunward, 1400), sky, 0, 0), id);
}
inline float hg(float mu, float g) {
    return (1 - g * g) / (4 * M_PI_F * pow(1 + g * g - 2 * g * mu, 1.5f));
}
kernel void towerImage(texture3d<float> fog [[texture(0)]], texture3d<float> light [[texture(1)]],
                       device uchar4 *image, constant uint2 &frame, constant float2 &view, // Middle and height, m.
                       uint2 id [[thread_position_in_grid]]) {
    float3 size = float3(N, N, Z) * dx, eye = float3(.5f * size.x, -4200, view.x - 160);
    float2 s = (float2(id) + .5f - .5f * float2(frame)) / frame.y * view.y;
    float3 target = float3(.5f * size.x + s.x, .5f * size.y, view.x - s.y);
    float3 d = normalize(target - eye);
    float up = 1 - (id.y + .5f) / frame.y;
    float3 sky = mix(float3(.33f, .44f, .66f), float3(.07f, .17f, .42f), up), color = 0;
    float T = 1, mu = dot(d, sunward), ds = .5f * dx;
    float jitter = .5f + .5f * cellHash(int3(int2(id), 5));
    for (float t = -eye.y / d.y + jitter * ds; t < (size.y - eye.y) / d.y && T > .004f; t += ds) {
        float3 u = (eye + t * d) / size;
        if (u.z < 0 || u.z > 1 || u.x < 0 || u.x > 1)
            continue;
        float sigma = fog.sample(fogSampler, u).r;
        if (sigma < 1e-5f)
            continue;
        float2 lit = light.sample(fogSampler, u).rg;
        // Later scattering orders are more diffuse and penetrate further.
        float direct = 0, weight = 1, g = .8f, reach = 1;
        for (int n = 0; n < 5; n++) {
            direct += weight * hg(mu, g) * exp(-reach * lit.x);
            weight *= .75f;
            reach *= .33f;
            g *= .45f;
        }
        float3 source = 5.f * direct * float3(1, .95f, .88f) + lit.y * float3(.30f, .38f, .52f);
        float a = 1 - exp(-sigma * ds);
        color += T * a * source;
        T *= 1 - a;
    }
    color += T * sky;
    color = color * (1 + color / 6) / (1 + color * .55f);
    color = pow(saturate(color), 1 / 2.2f);
    image[id.y * frame.x + id.x] = uchar4(uchar3(255 * color + .5f), 255);
}

// Full-resolution density carried by the coarse flow.
//
// A material map stores, for every cell, the displacement back to where its air
// started. Map 0 begins with the shape and is never reset. Maps 1 and 2 restart
// in turn, so fresh billows are always available in unstretched coordinates.
constant int mapLevels = 128;
struct Detail {
    float dt, period;
    float2 age;   // Seconds since maps 1 and 2 restarted.
    float2 seed;
    float start, stop; // Range of distortion at which patches of old detail give way.
    float relief;      // Height of new billows relative to their size.
    float tint;        // 1 colors refreshed cloud in the preview.
};
// First corners of the preview grid and of the original density.
constant float3 denseOrigin = float3(144, 352, 160), detailOrigin = float3(192, 404, 180);
constant float denseCell = 2;
constexpr sampler edgeSampler(coord::normalized, address::clamp_to_edge, filter::linear);

kernel void flowTexture(device const float4 *m, constant Level *l,
                        texture3d<float, access::write> flow [[texture(0)]],
                        uint3 p [[thread_position_in_grid]]) {
    int i = (p.z * N + p.y) * N + p.x;
    float below = p.z ? m[i - H].z / l[p.z - 1].upper : 0;
    flow.write(float4(.5f * (m[i].x + m[neighbor(i, 0, -1)].x) / l[p.z].rho,
                      .5f * (m[i].y + m[neighbor(i, 1, -1)].y) / l[p.z].rho,
                      .5f * (m[i].z / l[p.z].upper + below), 0), p);
}
inline float4 cubicWeights(float f) {
    return float4(f * (-.5f + f * (1 - .5f * f)), 1 + f * f * (-2.5f + 1.5f * f),
                  f * (.5f + f * (2 - 1.5f * f)), f * f * (-.5f + .5f * f));
}
// Follow the flow back one interval and look up the displacement found there.
kernel void moveMap(texture3d<float> flow [[texture(0)]], texture3d<float> old [[texture(1)]],
                    texture3d<float, access::write> out [[texture(2)]], constant Detail &s,
                    uint3 id [[thread_position_in_grid]]) {
    const float3 size = float3(N, N, mapLevels);
    float3 p = float3(id) + .5f;
    float3 mid = p - .5f * s.dt / dx * flow.sample(edgeSampler, p / size).xyz;
    float3 back = p - s.dt / dx * flow.sample(edgeSampler, mid / size).xyz;
    float3 q = back - .5f, base = floor(q), f = q - base;
    float4 x = cubicWeights(f.x), y = cubicWeights(f.y), z = cubicWeights(f.z);
    float3 sum = 0;
    for (int k = 0; k < 4; k++)
        for (int j = 0; j < 4; j++)
            for (int i = 0; i < 4; i++) {
                int3 c = clamp(int3(base) + int3(i, j, k) - 1, int3(0), int3(size) - 1);
                sum += x[i] * y[j] * z[k] * old.read(uint3(c)).xyz;
            }
    out.write(float4(sum + (back - p) * dx, 1), id);
}
kernel void startFog(device const float2 *form, texture3d<float, access::write> out [[texture(0)]],
                     uint3 p [[thread_position_in_grid]]) {
    out.write(float4(extinction * form[(p.z * N + p.y) * N + p.x].x), p);
}
kernel void clearMap(texture3d<float, access::write> out [[texture(0)]], uint3 id [[thread_position_in_grid]]) {
    out.write(float4(0, 0, 0, 1), id);
}
// Shape distortion from the map gradient G: sqrt(tr(G G^T) / 3) / det(G)^(1/3).
// It is 1 for any movement, rotation or even swelling, and grows with stretch.
// Stretching to 1.3 times the length gives 1.04, 1.8 gives 1.2 and 2 gives 1.29.
kernel void distortMap(texture3d<float> map [[texture(0)]], texture3d<float, access::write> out [[texture(1)]],
                       uint3 id [[thread_position_in_grid]]) {
    int3 top = int3(N, N, mapLevels) - 1;
    float3x3 g;
    for (int a = 0; a < 3; a++) {
        int3 step = 0;
        step[a] = 1;
        int3 hi = min(int3(id) + step, top), lo = max(int3(id) - step, int3(0));
        g[a] = (map.read(uint3(hi)).xyz - map.read(uint3(lo)).xyz) / ((hi - lo)[a] * dx);
        g[a][a] += 1;
    }
    float square = dot(g[0], g[0]) + dot(g[1], g[1]) + dot(g[2], g[2]);
    float volume = max(determinant(g), .02f);
    out.write(float4(sqrt(square / 3) / pow(volume, 1 / 3.f)), id);
}
// Smooth lookup, so cell boundaries leave no creases in the carried detail.
inline float4 smoothSample(texture3d<float> t, float3 p, float3 size) {
    p -= .5f;
    float3 i = floor(p), f = p - i, f2 = f * f, f3 = f2 * f;
    float3 w0 = (1 - f) * (1 - f) * (1 - f) / 6, w1 = (4 - 6 * f2 + 3 * f3) / 6, w3 = f3 / 6;
    float3 g0 = w0 + w1, g1 = 1 - g0;
    float3 lo = (i - .5f + w1 / g0) / size, hi = (i + 1.5f + w3 / g1) / size;
    float4 sum = 0;
    for (int n = 0; n < 8; n++) {
        bool3 b = bool3(n & 1, n & 2, n & 4);
        float3 w = select(g0, g1, b);
        sum += w.x * w.y * w.z * t.sample(edgeSampler, select(lo, hi, b));
    }
    return sum;
}
// Squared distance to the nearest scattered point, one per cell.
inline float cellular(float3 p, int seed) {
    int3 c = int3(floor(p));
    float best = 1;
    for (int k = -1; k <= 1; k++)
        for (int j = -1; j <= 1; j++)
            for (int i = -1; i <= 1; i++) {
                int3 o = c + int3(i, j, k), h = o + seed * 131;
                float3 site = float3(o) + .5f +
                              .5f * float3(cellHash(h), cellHash(h + int3(911, 0, 0)), cellHash(h + int3(0, 677, 0)));
                float3 d = p - site;
                best = min(best, dot(d, d));
            }
    return best;
}
// Height in metres of new detail. As in the last billowy pass of the procedural
// chain, cells of 27 m and their halvings erode round lobes with sharp creases.
// A broader set groups them, and small lobes gather on the crowns of large ones.
inline float billows(float3 p, float seed) {
    float lobe = 1 - cellular(p / 58, int(seed) + 5), height = 34 * lobe;
    float weight = 26, size = 26.7f, crown = lobe;
    for (int n = 0; n < 3; n++) {
        float cell = 1 - cellular(p / size + 7.3f * n, int(seed) + 11 * n);
        height += weight * crown * cell;
        crown = mix(1.f, cell, .5f);
        weight *= .5f;
        size *= .5f;
    }
    return height - 57;
}
kernel void denseFog(texture3d<float> fog [[texture(0)]], texture3d<float> detail [[texture(1)]],
                     texture3d<float> start [[texture(2)]], texture3d<float> map0 [[texture(3)]],
                     texture3d<float> map1 [[texture(4)]], texture3d<float> map2 [[texture(5)]],
                     texture3d<float> bend0 [[texture(6)]], texture3d<float, access::write> out [[texture(7)]],
                     constant Detail &s, constant float3 &detailSize, constant uint &slab,
                     constant uint &offset, // First output layer.
                     constant float4 &grid, // First corner and cell width in metres.
                     uint3 at [[thread_position_in_grid]]) {
    const float3 world = float3(N, N, Z) * dx, cells = float3(N, N, mapLevels);
    float3 p = grid.xyz + (float3(at) + float3(0, 0, slab) + .5f) * grid.w;
    float most = 0;
    for (int n = 0; n < 7; n++) {
        float3 o = 0;
        if (n)
            o[(n - 1) / 2] = n & 1 ? 16 : -16;
        most = max(most, fog.sample(fogSampler, (p + o) / world).r);
    }
    if (most <= 0 || p.z > (mapLevels - 2) * dz) {
        out.write(float4(0), at + uint3(0, 0, offset));
        return;
    }
    float here = smoothSample(fog, p / dx, float3(N, N, Z)).r;
    // The original cloud, followed back to where this air began.
    float3 home = p + smoothSample(map0, p / dx, cells).xyz;
    float old = extinction * detail.sample(fogSampler, (home - detailOrigin) / detailSize).r;
    float before = smoothSample(start, home / dx, float3(N, N, Z)).r;
    float bend = bend0.sample(edgeSampler, p / dx / cells).r;
    // Each patch gives way at its own limit. New billows start sunk below the
    // old surface and grow through it, and the old detail goes once covered.
    // Cutting from one to the other would show the smooth face of the cut.
    float patch = saturate(.5f + .5f * valueNoise(home / 55) + .3f * valueNoise(home / 23 + 9));
    float limit = mix(s.start, s.stop, patch);
    float grown = smoothstep(limit - .05f, limit + .05f, bend);
    // Cloud thickens as it rises and thins where it evaporates.
    old *= clamp((here + .002f) / (before + .002f), 0.f, 3.f);

    float fresh = 0;
    if (grown > 0) {
        float3 grad;
        for (int a = 0; a < 3; a++) {
            float3 o = 0;
            o[a] = 10;
            grad[a] = fog.sample(fogSampler, (p + o) / world).r - fog.sample(fogSampler, (p - o) / world).r;
        }
        float slope = length(grad);
        float height = 0;
        if (slope > 1e-4f) {
            float2 w = 1 - abs(2 * s.age / s.period - 1);
            // Patches also change between the two sets at different times. A set
            // is never chosen at weight 0, when its map restarts.
            float turn = .4f * clamp(1.4f * valueNoise(p / 60 + 21), -1.f, 1.f);
            float pick = saturate(.5f + (w.x - w.y + turn) / 1.2f); // About 24 s in all.
            float3 q1 = p + smoothSample(map1, p / dx, cells).xyz, q2 = p + smoothSample(map2, p / dx, cells).xyz;
            // The incoming set rises through the other, which then sinks away.
            // Both stand at full height midway, where an average would be flat.
            float one = pick > 0 ? billows(q1, s.seed.x) - 32 * max(0.f, 1 - 2 * pick) : -100;
            float two = pick < 1 ? billows(q2, s.seed.y) - 32 * max(0.f, 2 * pick - 1) : -100;
            height = clamp(s.relief * max(one, two), -30.f, 14.f) - 34 * (1 - grown);
        }
        // Push the coarse surface out or in along its normal, then sharpen it.
        float3 q = p + (slope > 0 ? grad / slope : 0) * height;
        float moved = smoothSample(fog, q / dx, float3(N, N, Z)).r;
        // A narrow ramp gives the crisp edge that the coarse grid cannot hold.
        fresh = max(moved, .08f) * smoothstep(.0075f, .0095f, moved);
    }
    old *= 1 - smoothstep(.6f, 1.f, grown);
    out.write(float4(max(fresh, old), fresh > old ? 0 : 1, 0, 0), at + uint3(0, 0, offset));
}
// Occupied 4 m blocks, used on the CPU to find pieces apart from the cloud.
kernel void denseBlocks(texture3d<float> fog [[texture(0)]], device uchar *blocks [[buffer(0)]],
                        uint3 id [[thread_position_in_grid]]) {
    float most = 0;
    for (uint n = 0; n < 8; n++)
        most = max(most, fog.read(2 * id + uint3(n & 1, n >> 1 & 1, n >> 2)).r);
    uint3 size = uint3(fog.get_width(), fog.get_height(), fog.get_depth()) / 2;
    blocks[(id.z * size.y + id.y) * size.x + id.x] = most > .02f; // Haze is no link.
}
// Fade blocks by their level, 0 for hidden and 12 for full. The texture is a
// view of the two half floats as one integer, which can be updated in place.
kernel void fadeLoose(texture3d<uint, access::read_write> fog [[texture(0)]],
                      device const uchar *levels [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    uint3 size = uint3(fog.get_width(), fog.get_height(), fog.get_depth()) / 2, c = id / 2;
    uchar level = levels[(c.z * size.y + c.y) * size.x + c.x];
    if (level >= 12)
        return;
    half2 value = as_type<half2>(fog.read(id).r);
    if (value.x > 0) {
        value.x *= level / 12.f;
        fog.write(uint4(as_type<uint>(value)), id);
    }
}
inline float denseDepth(texture3d<float> fog, float3 p, float3 d, float reach, float ds) {
    float3 size = float3(fog.get_width(), fog.get_height(), fog.get_depth());
    float sum = 0;
    for (float t = 1.2f * denseCell, step = denseCell; t < reach && sum < 120; t += step, step = min(ds, step * 1.12f)) {
        float3 u = (p + t * d) / (size * denseCell);
        if (any(u < 0) || any(u > 1))
            break;
        sum += step * fog.sample(fogSampler, u).r;
    }
    return sum;
}
kernel void denseShade(texture3d<float> fog [[texture(0)]], texture3d<float, access::write> light [[texture(1)]],
                       constant uint &slab, uint3 at [[thread_position_in_grid]]) {
    uint3 id = at + uint3(0, 0, slab);
    float3 size = float3(fog.get_width(), fog.get_height(), fog.get_depth()) * denseCell;
    float3 p = (float3(id) + .5f) * 2 * denseCell;
    float near = 0;
    for (int n = 0; n < 8; n++)
        near = max(near, fog.sample(fogSampler, (p + 4 * (float3(n & 1, n >> 1 & 1, n >> 2) * 2 - 1)) / size).r);
    if (near == 0) {
        light.write(float4(0, 1, 0, 0), id);
        return;
    }
    float sky = 0;
    const float3 up[] = {float3(0, 0, 1), float3(.8f, 0, .6f), float3(-.4f, .69f, .6f),
                         float3(-.4f, -.69f, .6f), float3(0, -.98f, .2f)};
    for (auto d : up)
        sky += exp(-.12f * denseDepth(fog, p, d, 350, 12)) / 5;
    light.write(float4(denseDepth(fog, p, sunward, 900, 9), sky, 0, 0), id);
}
kernel void denseImage(texture3d<float> fog [[texture(0)]], texture3d<float> light [[texture(1)]],
                       device uchar4 *image, constant uint2 &frame, constant float2 &view, constant Detail &s,
                       uint2 id [[thread_position_in_grid]]) {
    float3 size = float3(fog.get_width(), fog.get_height(), fog.get_depth()) * denseCell;
    float3 middle = float3(.5f * N * dx, .5f * N * dx, view.x), eye = float3(middle.x, -4200, view.x - 160);
    float2 o = (float2(id) + .5f - .5f * float2(frame)) / frame.y * view.y;
    float3 d = normalize(middle + float3(o.x, 0, -o.y) - eye);
    float up = 1 - (id.y + .5f) / frame.y;
    float3 sky = mix(float3(.33f, .44f, .66f), float3(.07f, .17f, .42f), up), color = 0;
    float T = 1, mu = dot(d, sunward), ds = .75f * denseCell;
    float t = (denseOrigin.y - eye.y) / d.y + (.5f + .5f * cellHash(int3(int2(id), 5))) * ds;
    for (; t < (denseOrigin.y + size.y - eye.y) / d.y && T > .004f; t += ds) {
        float3 u = (eye + t * d - denseOrigin) / size;
        if (any(u < 0) || any(u > 1))
            continue;
        float2 sample = fog.sample(fogSampler, u).rg;
        if (sample.x < 1e-5f)
            continue;
        float2 lit = light.sample(edgeSampler, u).rg;
        float direct = 0, weight = 1, g = .8f, reach = 1;
        for (int n = 0; n < 5; n++) {
            direct += weight * hg(mu, g) * exp(-reach * lit.x);
            weight *= .75f;
            reach *= .33f;
            g *= .45f;
        }
        float3 source = 5.f * direct * float3(1, .95f, .88f) + lit.y * float3(.30f, .38f, .52f);
        source *= mix(float3(1), float3(1, .55f, .25f), s.tint * (1 - sample.y));
        float a = 1 - exp(-sample.x * ds);
        color += T * a * source;
        T *= 1 - a;
    }
    color += T * sky;
    color = color * (1 + color / 6) / (1 + color * .55f);
    color = pow(saturate(color), 1 / 2.2f);
    image[id.y * frame.x + id.x] = uchar4(uchar3(255 * color + .5f), 255);
}
