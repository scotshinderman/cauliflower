#pragma once
#include "Simplex.hpp"
#include "ShapeGeometry.hpp"
#include <cstdint>
#include <random>

namespace shape {
// Independent sampler for shape_run. Settings seed noise and scatter
// without captured streams, noise tables or reference points.
// distort updates guide positions, primary and secondary assign radii.
// ShapeGeometry.hpp handles population growth and writes the snapshots.
struct Native {
    Settings cfg;
    // Systematic sampling on a shuffled list of eligible parents.
    // Seven per forty approximates the observed mean across the growth passes.
    bool emit(const Stream &a, size_t index) const {
        return ((index * 7 + unsigned(a.gate * 40)) % 40) < 7;
    }
    static uint32_t mix(uint32_t x) {
        x ^= x >> 16;
        x *= 0x7feb352du;
        x ^= x >> 15;
        x *= 0x846ca68bu;
        return x ^ (x >> 16);
    }
    static float uniform(uint32_t x) { return float(x >> 8) * 0x1p-24f; }
    static float perlin(V p, uint32_t seed) {
        int x = int(std::floor(p.x)), z = int(std::floor(p.z));
        float u = p.x - x, v = p.z - z;
        auto fade = [](float a) { return a * a * a * (a * (a * 6 - 15) + 10); };
        auto dot = [&](int i, int j) {
            auto h = mix(seed ^ ((x + i) * 0x9e3779b9u) ^ ((z + j) * 0x85ebca6bu));
            float a = (u - i) * (h & 1 ? 1 : -1), b = (v - j) * (h & 2 ? 1 : -1);
            return h & 4 ? (a + b) * .70710678f : (h & 8 ? a : b);
        };
        return std::lerp(std::lerp(dot(0, 0), dot(1, 0), fade(u)),
                         std::lerp(dot(0, 1), dot(1, 1), fade(u)), fade(v));
    }
    void distort(Cloud &lines) const {
        for (auto &a : lines) {
            V p = a.p * .2f + V{.92f, 0, .38f}, d;
            float weight = .6f * cfg.distortion;
            for (int k = 0; k <= 3; k++) {
                d.x += weight * perlin(p, cfg.offset);
                d.z += weight * perlin(p, cfg.offset + 1);
                p = p * 2.01234f;
                weight *= .5f;
            }
            a.p = a.p + d;
        }
    }
    // Approximate the two corrected scalar fields with simplex fBm and a
    // smooth CDF. The primary field is evaluated only on horizontal guides.
    static float field(V p, int seed, int octaves, float contrast) {
        auto phase = [&](int i) { return uniform(mix(uint32_t(seed) + i)) * 53.f; };
        p = p + V{phase(1), phase(2), phase(3)};
        float value = 0, weight = 1;
        for (int k = 0; k <= octaves; k++) {
            value += weight * noise::simplex(p.x, p.y, p.z);
            p = p * 2.01234f;
            weight *= .5f;
        }
        return .5f + .5f * std::erf(contrast * value);
    }
    void primary(Cloud &a) const {
        for (auto &q : a) {
            float u = field(q.p * 10, cfg.seed, 3, 1.55f);
            q.r = .1f * std::lerp(cfg.minimum, cfg.maximum, u);
        }
    }
    void secondary(int k, Cloud &a) const {
        for (auto &q : a)
            q.r *= .75f + .5f * field(q.p * 20, cfg.offset + 1 + 10 * k, 6, 1.95f);
    }
    std::vector<Stream> samples(int k, size_t count) const {
        // First five 3D Sobol points in eighths. A per-parent digital shift
        // preserves stratification while decorrelating neighboring emitters.
        constexpr unsigned sobol[5][3] = {{0, 0, 0}, {4, 4, 4}, {6, 2, 2}, {2, 6, 6}, {3, 3, 5}};
        std::vector<Stream> out(count);
        std::mt19937 shuffle(cfg.offset + 2);
        for (size_t i = 0; i < count; i++) {
            auto &a = out[i];
            a.rank = i;
            uint32_t seed = mix(uint32_t(i) ^ mix(cfg.offset + 1 + k));
            a.gate = uniform(mix(cfg.offset + 900 + k));
            for (int j = 0; j < 5; j++) {
                auto axis = [&](int d) { return uniform(mix(seed + d) ^ (sobol[j][d] << 29)); };
                a.u[j] = {axis(0), axis(1), axis(2)};
            }
        }
        for (size_t i = count; i > 1; i--) {
            size_t j = (uint64_t(shuffle()) * i) >> 32;
            std::swap(out[i - 1].rank, out[j].rank);
        }
        return out;
    }
};
} // namespace shape
