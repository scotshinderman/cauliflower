// Noise that displaces the cloud surface, for the dense and sparse billow kernels.
#pragma once
#include "NodeComputeTypes.hpp"
using nodecompute::leafVoxelCount;
using Params = nodecompute::BillowyParams;
using Basis = nodecompute::BasisTable;
using FlowTable = nodecompute::FlowTable;

// Flow.cpp, with packed 3x3 Jacobians (no float3 padding).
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
// The reflected 4D simplex stencil and analytic derivative follow XNoise4.cpp.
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
