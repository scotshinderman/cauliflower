#pragma once
#include "Flow.hpp"
#include "Mask.hpp"
#include "Warp.hpp"
#include <cstdint>
#include <simd/simd.h>

namespace billowy {
inline uint32_t hashCell(I p) {
    uint32_t h = p.x * 0x9e3779b9u ^ p.y * 0x85ebca6bu ^ p.z * 0xc2b2ae35u ^ p.w * 0x27d4eb2du;
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    h *= 0x846ca68bu;
    return h ^ (h >> 16);
}
// Independent simplex lattice. Differentiate the fourth-power radial
// kernel analytically so each octave can bend the following octaves.
inline Sample simplex(V p) {
    constexpr float skew = .3090169944f, unskew = .1381966011f;
    V cell = __builtin_elementwise_floor(p + skew * simd_reduce_add(p));
    V f = p - cell + unskew * simd_reduce_add(cell);
    I i = __builtin_convertvector(cell, I);
    I rank = {};
    for (int a = 0; a < 3; a++)
        for (int b = a + 1; b < 4; b++) {
            bool higher = f[a] > f[b];
            rank[a] += higher;
            rank[b] += !higher;
        }
    Sample s{};
    for (int j = 0; j <= 4; j++) {
        I offset = -(rank >= 4 - j);
        V d = f - __builtin_convertvector(offset, V) + unskew * j;
        float t = .6f - simd_dot(d, d);
        if (t <= 0)
            continue;
        uint32_t h = hashCell(i + offset);
        V g = {h & 1 ? 1.f : -1.f, h & 2 ? 1.f : -1.f, h & 4 ? 1.f : -1.f, h & 8 ? 1.f : -1.f};
        g[(h >> 4) & 3] = 0;
        float dot = simd_dot(d, g), t3 = t * t * t;
        s.value += t3 * t * dot;
        s.gradient += t3 * (t * g - 8 * dot * d);
    }
    s.value *= 7.8f;
    s.gradient *= 7.8f;
    return s;
}
// One jittered site per cell. The detail branch uses squared distance.
inline float cellular(V p) {
    V b = __builtin_elementwise_floor(p), f = p - b;
    I cell = __builtin_convertvector(b, I);
    float best = 1;
    for (int x = -1; x <= 1; x++)
        for (int y = -1; y <= 1; y++)
            for (int z = -1; z <= 1; z++) {
                I k = {x, y, z, 0};
                V d = f - __builtin_convertvector(k, V);
                d.w = 0;
                V outside = d - simd_clamp(d, V{}, V{1, 1, 1, 1});
                if (simd_dot(outside, outside) >= best)
                    continue;
                uint32_t h = hashCell(cell + k);
                d -= V{float(h & 1023), float((h >> 10) & 1023), float((h >> 20) & 1023), 0} /
                     1024.f;
                best = std::min(best, simd_dot(d, d));
            }
    return best;
}
struct BillowyPreset {
    float amplitude;
    float scale;
    float offset;
    float gamma;
    float reach;
};

// Only the two presets in basic_billowy_cloud.hip. The first shrinks
// its feature size and amplitude together. The second runs once.
inline BillowyPreset billowyPreset(bool fine, int pass) {
    float attenuation = std::pow(.432801f, pass);
    float amplitude = fine ? .5f : attenuation;
    return {
        amplitude,
        fine ? .5f : 1.82801f * attenuation,
        fine ? 100.f : 1.82801f * pass,
        2.2f * float(std::pow(.35f, pass)),
        amplitude * (fine ? .6f : .75f),
    };
}

struct Displacement {
    const XNoise4 *basis;
    const Flow *flow;
    bool detail;
    float amplitude, scale, offset, gamma, reach;
    Displacement(bool fine, int pass)
        : basis(selectedBasis()), flow(selectedFlow()), detail(fine) {
        BillowyPreset p = billowyPreset(fine, pass);
        amplitude = p.amplitude;
        scale = p.scale;
        offset = p.offset;
        gamma = p.gamma;
        reach = p.reach;
    }
    // Approximate VEX flow noise with decorrelated 3D simplex channels.
    // Coordinates move in noise space, never in the source density grid.
    V legacyAdvect(V p) const {
        V q = p / (scale * 2), d = {};
        float weight = amplitude * 7 * .225f;
        for (int i = 0; i < 6; i++) {
            d += weight * V{cut::simplex(q.x, q.y, q.z), cut::simplex(q.x + 17, q.y, q.z),
                            cut::simplex(q.x, q.y + 31, q.z), 0};
            q *= 2;
            weight *= .1f;
        }
        return p + d;
    }
    V advect(V p) const {
        if (!flow)
            return legacyAdvect(p);
        F3 d = flow->displacement(p.xyz, scale, amplitude, [](int, F3, F3) {});
        return p + V{d.x, d.y, d.z, 0};
    }
    float shape(float v) const {
        v = std::clamp(v, 0.f, 1.f);
        float x = 2 * std::min(v, 1 - v);
        float gain = .5f * x / (3 - 2 * x);
        return std::pow(v < .5f ? gain : 1 - gain, gamma);
    }
    float field(V p, float layer) const {
        float rough = detail ? .5f : .65f;
        float v;
        if (basis) {
            // Both SOPs call the same 4D fractal before their separate
            // gain and Worley operations. The detail preset disables flow.
            v = fractal(*basis, p, layer, scale, offset, rough, [](int, const WarpStep &) {});
        } else {
            V q = p / scale - offset;
            q.w = layer;
            V warp = {};
            float result = 0, w = 1, sum = 0;
            for (int i = 0; i < 8; i++) {
                Sample s = simplex(q + warp);
                result += w * (.5f + 2 * s.value);
                sum += w;
                w *= rough;
                warp += 1.3f * std::sqrt(w) * s.gradient;
                q *= 2.01234f;
            }
            v = result / sum;
        }
        if (!detail)
            return shape(v);

        // Approximate cellular erosion separately from the simplex warp.
        V cell = p - 100.f;
        cell.w = 0;
        float erosion = 0, w = 1, sum = 0;
        for (int i = 0; i < 8; i++) {
            erosion += w * (1 - .84f * cellular(cell));
            sum += w;
            w *= rough;
            cell *= 2.01234f;
        }
        float a = 5 * std::pow(std::clamp(2 * erosion / sum - 1, 0.f, 1.f), 2.2f);
        return std::clamp((v - 1 + a) / (.2f + a), 0.f, 1.f);
    }
    // Input is a closest surface point in scene units. The fourth component
    // selects a noise layer inside field(). Return a scalar offset before the
    // caller applies history, amplitude and conversion to voxel units.
    float operator()(V surface) const {
        if (detail)
            return std::max(0.f, field(surface, 0) - .4f);
        V p = advect(surface);
        return std::max(field(p, 0), field(p, 10)) - .25f;
    }
};
} // namespace billowy
