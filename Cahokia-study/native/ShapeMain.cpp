#include "ShapeGeometry.hpp"
#include "Simplex.hpp"
#include <charconv>
#include <cmath>
#include <cstdint>
#include <iostream>
#include <random>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

namespace shape {
// Independent sampler for shape_run. Settings seed noise and scatter
// without captured streams, noise tables or reference points.
// distort updates guide positions, primary and secondary assign radii.
// ShapeGeometry.cpp handles population growth and writes the snapshots.
struct Native : Sampler {
    const Settings cfg;
    explicit Native(const Settings &settings) : cfg(settings) {}
    // Systematic sampling on a shuffled list of eligible parents.
    // Seven per forty approximates the observed mean across the growth passes.
    bool emit(const Stream &a, size_t index) override {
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
    void distort(Cloud &lines) override {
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
    void primary(Cloud &a) override {
        for (auto &q : a) {
            float u = field(q.p * 10, cfg.seed, 3, 1.55f);
            q.r = .1f * std::lerp(cfg.minimum, cfg.maximum, u);
        }
    }
    void secondary(int k, Cloud &a) override {
        for (auto &q : a)
            q.r *= .75f + .5f * field(q.p * 20, cfg.offset + 1 + 10 * k, 6, 1.95f);
    }
    std::vector<Stream> samples(int k, size_t count) override {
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

template <class T> T parse(std::string_view s, T lo, T hi) {
    T v;
    auto end = s.data() + s.size();
    auto result = std::from_chars(s.data(), end, v);
    if (result.ec != std::errc{} || result.ptr != end || !(v >= lo && v <= hi))
        throw std::runtime_error("Invalid shape parameter: " + std::string(s));
    return v;
}
int commandShapeGenerate(int argc, char **argv) {
    try {
        if (argc != 2 && argc != 11)
            throw std::runtime_error(
                "Cahokia shape-generate DIR [seed length width distortion offset lift min max passes]");
        shape::Settings c;
        if (argc == 11) {
            c.seed = parse(argv[2], 0, 1000000);
            c.length = parse(argv[3], .2f, 8.f);
            c.width = parse(argv[4], .1f, 2.f);
            c.distortion = parse(argv[5], 0.f, 3.f);
            c.offset = parse(argv[6], 0, 1000000);
            c.lift = parse(argv[7], 0.f, 2.f);
            c.minimum = parse(argv[8], .1f, 4.f);
            c.maximum = parse(argv[9], c.minimum, 4.f);
            c.passes = parse(argv[10], 1, 6);
        }
        std::filesystem::create_directories(argv[1]);
        shape::Native sampler(c);
        shape::generate(c, sampler, argv[1]);
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
    return 0;
}
