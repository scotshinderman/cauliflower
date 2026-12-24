// VDB data stays Z-fastest. All positions are in global index space until
// the closest surface point is converted to scene units for noise sampling.
#include <metal_stdlib>
using namespace metal;
#include "NodeComputeTypes.hpp"
using Box = nodecompute::Box;
using Params = nodecompute::BillowyParams;
using Basis = nodecompute::BasisTable;
using FlowTable = nodecompute::FlowTable;

inline uint indexOf(int3 p, Box box) {
    int3 q = p - box.lo.xyz;
    return (q.x * box.size.y + q.y) * box.size.z + q.z;
}
inline float getValue(device const float *v, Box box, int3 p, float bg) {
    int3 q = p - box.lo.xyz;
    if (any(q < 0) || any(q >= box.size.xyz))
        return bg;
    return v[indexOf(p, box)];
}
inline float sampleGrid(device const float *v, Box box, float3 p, float bg) {
    int3 low = int3(floor(p));
    float3 f = p - float3(low);
    float row[4];
    for (int j = 0; j < 4; ++j) {
        int3 q = low + int3(j / 2, j % 2, 0);
        float a = getValue(v, box, q, bg);
        row[j] = a + f.z * (getValue(v, box, q + int3(0, 0, 1), bg) - a);
    }
    float a = row[0] + f.y * (row[1] - row[0]), b = row[2] + f.y * (row[3] - row[2]);
    return a + f.x * (b - a);
}

// Flow.hpp, with packed 3x3 Jacobians (no float3 padding).
inline float3 flowNoise(float3 p, device const FlowTable &table) {
    int3 i = int3(floor(p));
    float3 f = p - float3(i), t = f * f * (3 - 2 * f);
    float3 c[8];
    for (int k = 0; k < 8; ++k) {
        int3 corner = int3(k & 1, (k >> 1) & 1, k >> 2);
        int3 a = (i + corner) & 8191;
        int h = table.axis[0][a.x] ^ table.axis[1][a.y] ^ table.axis[2][a.z];
        device const float *g = table.gradient[h];
        float3 d = f - float3(corner);
        c[k] = d.x * float3(g[0], g[1], g[2]) + d.y * float3(g[3], g[4], g[5]) +
               d.z * float3(g[6], g[7], g[8]);
    }
    for (int a = 0; a < 3; ++a)
        for (int j = 0; j < (4 >> a); ++j)
            c[j] = c[2 * j] + t[a] * (c[2 * j + 1] - c[2 * j]);
    return (c[0] + .5f) - .5f;
}

struct NoiseSample {
    float value;
    float4 gradient;
};
inline float sum4(float4 x) { return x.x + x.y + x.z + x.w; }
// The reflected 4D simplex stencil and analytic derivative follow XNoise4.hpp.
inline NoiseSample xnoise(float4 p, device const Basis &table) {
    constexpr float stretch = -.1381966011250105f, squish = .30901699437494745f;
    p *= 1.25f;
    float4 lattice = p + stretch * sum4(p);
    float4 cell = floor(lattice);
    float4 base = p - (cell + squish * sum4(cell));
    float4 f = lattice - cell;
    float height = sum4(f);
    bool upper = height > 2;
    if (upper) {
        height = 4 - height;
        f = 1 - f;
    }
    int order[4] = {0, 1, 2, 3};
    for (int i = 1; i < 4; ++i) {
        int j = i;
        while (j > 0 && f[i] > f[order[j - 1]]) {
            order[j] = order[j - 1];
            --j;
        }
        order[j] = i;
    }
    int4 a = 0, b = 0, c = 0, d = 0;
    a[order[0]] = 1;
    b[order[1]] = 1;
    c[order[2]] = 1;
    d[order[3]] = 1;
    int4 vertices[13] = {a, b, c, d};
    int n = 4;
    if (height <= 1) {
        vertices[n++] = int4(0);
        if (1 - height > f[order[1]]) {
            vertices[n++] = a - b;
            vertices[n++] = a - c;
            vertices[n++] = a - d;
        } else {
            vertices[n++] = a + b;
            vertices[n++] = a + b - c;
            vertices[n++] = a + b - d;
        }
    } else {
        vertices[n++] = a + b;
        vertices[n++] = a + c;
        vertices[n++] = a + d;
        vertices[n++] = b + c;
        vertices[n++] = b + d;
        vertices[n++] = c + d;
        vertices[n++] = 2 - height > f[order[0]] ? int4(0) : 2 * a;
        if (2 - height < f[order[2]]) {
            vertices[n++] = a + b + c;
            vertices[n++] = a + b + c - d;
        } else {
            vertices[n++] = a + b - c;
            vertices[n++] = a + b - d;
        }
    }
    float value = 0;
    float4 derivative = 0;
    for (int j = 0; j < n; ++j) {
        int4 k = upper ? 1 - vertices[j] : vertices[j];
        float4 x = base - float4(k) - squish * sum4(float4(k));
        float r = 2 - x.x * x.x - x.y * x.y - x.z * x.z - x.w * x.w;
        if (r <= 0)
            continue;
        int4 ix = (int4(cell) + k) & 8191;
        int h =
            table.perm[0][ix.x] ^ table.perm[1][ix.y] ^ table.perm[2][ix.z] ^ table.perm[3][ix.w];
        float4 g = float4(table.gradients[h], table.gradients[h + 1], table.gradients[h + 2],
                          table.gradients[h + 3]);
        float product = sum4(g * x), r2 = r * r;
        value += r2 * r2 * product;
        derivative += r2 * r * (r * g - 8 * product * x);
    }
    return NoiseSample{.5f + value / 12, derivative * (1.25f / 12)};
}

inline float fractalNoise(float3 p, float layer, constant Params &cfg, device const Basis &basis) {
    float scale = cfg.preset.y;
    float4 origin = float4(p - cfg.preset.z * scale, layer - 1);
    float4 freq = float4(float3(1.f / scale), 1), warp = 0;
    float result = 0, weight = 1, total = 0;
    for (int j = 0; j < 8; ++j) {
        float4 pos = origin * freq + warp;
        pos.w += 1;
        NoiseSample s = xnoise(pos, basis);
        result += weight * (.5f + 2 * (s.value - .5f));
        total += weight;
        weight *= cfg.fine ? .5f : .65f;
        warp += s.gradient * .65f * sqrt(weight) * 2;
        freq *= 2.01234f;
    }
    float v = saturate(result / total);
    if (cfg.fine)
        return result / total;
    float x = 2 * min(v, 1 - v), gain = .5f * x / (3 - 2 * x);
    return pow(v < .5f ? gain : 1 - gain, cfg.preset.w);
}

inline float cellularNoise(float3 p) {
    int3 cell = int3(floor(p));
    float3 f = p - float3(cell);
    float best = 1;
    for (int x = -1; x <= 1; ++x)
        for (int y = -1; y <= 1; ++y)
            for (int z = -1; z <= 1; ++z) {
                int3 k = int3(x, y, z);
                float3 d = f - float3(k), outside = d - saturate(d);
                if (dot(outside, outside) >= best)
                    continue;
                uint3 q = uint3(cell + k);
                uint h = q.x * 0x9e3779b9u ^ q.y * 0x85ebca6bu ^ q.z * 0xc2b2ae35u;
                h = (h ^ (h >> 16)) * 0x7feb352du;
                h = (h ^ (h >> 15)) * 0x846ca68bu;
                h ^= h >> 16;
                d -= float3(uint3(h, h >> 10, h >> 20) & 1023u) / 1024.f;
                best = min(best, dot(d, d));
            }
    return best;
}
inline float displaceNoise(float3 p, constant Params &cfg, device const Basis &basis,
                    device const FlowTable &flow) {
    float weight = 1;
    if (!cfg.fine) {
        float3 q = p * (1.f / (2 * cfg.preset.y)), delta = 0;
        for (int j = 0; j < 7; ++j) {
            delta += weight * flowNoise(q, flow);
            q *= 2;
            weight *= .1f;
        }
        p += delta * (7 * cfg.preset.x);
        return max(fractalNoise(p, 0, cfg, basis), fractalNoise(p, 10, cfg, basis)) - .25f;
    }
    float v = fractalNoise(p, 0, cfg, basis);
    float3 q = p - 100;
    float erosion = 0, total = 0;
    for (int j = 0; j < 8; ++j) {
        erosion += weight * (1 - .84f * cellularNoise(q));
        total += weight;
        weight *= .5f;
        q *= 2.01234f;
    }
    float a = 5 * pow(saturate(2 * erosion / total - 1), 2.2f);
    return max(0.f, saturate((v - 1 + a) / (.2f + a)) - .4f);
}

// One thread per slot in a dilated VDB leaf. Inactive slots never reach
// the expensive noise loop. Output is (displaced density, next-pass history).
#ifndef CAHOKIA_SPARSE
kernel void billow(constant Params &cfg, device const int4 *origins, device const float *density,
                   device const float *dist, device const float *prior, device const Basis &basis,
                   device const FlowTable &flow, device float2 *out,
                   uint i [[thread_position_in_grid]]) {
    uint leaf = cfg.firstLeaf + i / CAHOKIA_LEAF_VOXEL_COUNT, slot = i % CAHOKIA_LEAF_VOXEL_COUNT;
    int3 coord = origins[leaf].xyz + int3(slot / 64, (slot / 8) % 8, slot % 8);
    uint index = leaf * CAHOKIA_LEAF_VOXEL_COUNT + slot;
    float2 result = out[index];
    if (result.y < 0)
        return;
    float3 p = float3(coord), s = cfg.fine ? p : p * .5f;
    float d = sampleGrid(dist, cfg.sdf, s, 1e6f);
    if (abs(d) <= cfg.reach + 3 * cfg.dx || result.x > 0) {
        float3 normal;
        for (int j = 0; j < 3; ++j) {
            float3 h = 0;
            h[j] = 1;
            normal[j] =
                sampleGrid(dist, cfg.sdf, s + h, 1e6f) - sampleGrid(dist, cfg.sdf, s - h, 1e6f);
        }
        float len = length(normal);
        if (len > 0 && isfinite(d) && abs(d) < 1000) {
            normal /= len;
            float3 closest = p - normal * (d / cfg.dx);
            float prev = cfg.history.size.x ? sampleGrid(prior, cfg.history, closest, 1.f) : 1.f;
            float amount = displaceNoise(closest * cfg.dx, cfg, basis, flow) * prev;
            result = float2(
                sampleGrid(density, cfg.density, p - normal * (amount * cfg.preset.x / cfg.dx), 0),
                (amount + prev) * .5f);
        }
    }
    out[index] = result;
}
#endif

// The wisp grid includes the same padded source and upper cut as HeroTransport.
// Reuse the SDF buffer for X offsets once each voxel has read its wind mask.
using WindParams = nodecompute::WindParams;
inline int3 positionOf(uint i, Box b) {
    uint nz = b.size.z, ny = b.size.y;
    return b.lo.xyz + int3(i / (ny * nz), (i / nz) % ny, i % nz);
}
#ifndef CAHOKIA_SPARSE
kernel void windOffsets(constant WindParams &params, device const FlowTable &table,
                        device const float *upper, device float *vx, device float *vy,
                        device float *vz, uint tid [[thread_position_in_grid]]) {
    uint i = tid + params.plane.w;
    int3 p = positionOf(i, params.box);
    float limit = upper[(p.x - params.plane.x) * params.plane.z + p.z - params.plane.y];
    float3 vel = 0;
    float mask = saturate(limit - p.y * .05f);
    if (mask > 0) {
        float3 q = float3(p) * .025f;
        float weight = 1;
        for (int j = 0; j <= 8; ++j) {
            vel += weight * flowNoise(q, table);
            weight *= .5f;
            q *= 2;
        }
        vel *= float3(25.f / 6, 8.75f / 6, 25.f / 6);
        vel.x += .35f * saturate(vx[i]);
        vel *= -20 * mask;
    }
    vx[i] = vel.x;
    vy[i] = vel.y;
    vz[i] = vel.z;
}
#endif

#ifndef CAHOKIA_SPARSE
kernel void transportFog(constant WindParams &params, device const float *src, device float *dst,
                         device const float *vx, device const float *vy, device const float *vz,
                         uint tid [[thread_position_in_grid]]) {
    uint i = tid + params.plane.w;
    Box box = params.box;
    float3 p = float3(positionOf(i, box)) + float3(vx[i], vy[i], vz[i]);
    // Match the CPU's zero extension including the last row of each axis.
    if (any(p < float3(box.lo.xyz)) || any(p >= float3(box.lo.xyz + box.size.xyz - 1))) {
        dst[i] = 0;
        return;
    }
    dst[i] = sampleGrid(src, box, p, 0);
}
#endif
