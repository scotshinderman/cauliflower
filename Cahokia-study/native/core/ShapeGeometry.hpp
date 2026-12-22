#pragma once
// Geometry shared by the standalone sampler and the diagnostic replay worker.
#include <algorithm>
#include <array>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <map>
#include <stdexcept>
#include <vector>

namespace shape {
struct V {
    float x = 0, y = 0, z = 0;
    V operator+(V a) const { return {x + a.x, y + a.y, z + a.z}; }
    V operator-(V a) const { return {x - a.x, y - a.y, z - a.z}; }
    V operator*(float f) const { return {x * f, y * f, z * f}; }
    float length() const { return std::sqrt(x * x + y * y + z * z); }
    V unit() const {
        float d = length();
        return d > 0 ? *this * (1 / d) : V{0, 0, 1};
    }
};
// Internal growth state. The normal orients child scatter and fresh marks
// eligible parents. Only position and radius cross the .points boundary.
struct Particle {
    V p;
    float r = 0;
    V n = {0, 0, 1};
    bool fresh = true;
};
using Cloud = std::vector<Particle>;
struct Stream {
    size_t rank;
    float gate;
    V u[5];
};

struct Settings {
    int seed = 1, offset = 30, passes = 3;
    float length = 2, width = .25f, distortion = 1, lift = 1, minimum = 1, maximum = 2;
};
struct Files {
    std::filesystem::path directory;
    void operator()(const std::string &stage, const Cloud &a) const {
        std::ofstream out(directory / (stage + ".points"));
        out << std::setprecision(9);
        for (auto &q : a)
            out << q.p.x << " " << q.p.y << " " << q.p.z << " " << q.r << "\n";
        out.close();
        if (!out)
            throw std::runtime_error("Cannot save " + stage);
    }
};
// Shortest rotation taking local +Z to N. The template also rotates the
// inherited normal when generating the initial secondary population.
inline V orient(V n, V v) {
    if (n.z < -.9999999f)
        return {v.x, -v.y, -v.z};
    float d = n.x * v.x + n.y * v.y;
    float t = v.z - d / (1 + n.z);
    return {v.x + t * n.x, v.y + t * n.y, v.z * n.z - d};
}
inline Particle scatter(Particle a, V u, float reach) {
    float r = std::pow(u.x, 1.f / 3), phi = 6.28318530718f * u.y, z = 2 * u.z - 1;
    float xy = r * std::sqrt(1 - z * z);
    V v = {xy * std::cos(phi), xy * std::sin(phi), r * z};
    return {a.p + orient(a.n, v) * (a.r * reach), a.r, orient(a.n, a.n).unit()};
}

// Build parallel guides, distort and center the pair, then resample
// each polyline at equal arc lengths with a maximum separation of 0.1.
template <class Sampler, class Output>
Cloud guides(const Settings &cfg, Sampler &sampler, Output &write) {
    Cloud lines;
    int segments = int(std::ceil(cfg.length / .1f));
    int rows = std::max(2, int(cfg.width / .1f));
    for (int j = 0; j < rows; j++)
        for (int i = 0; i <= segments; i++) {
            float z = cfg.width * (float(j) / (rows - 1) - .5f);
            lines.push_back({{i * (cfg.length / segments) - cfg.length * .5f, 0, z}});
        }
    sampler.distort(lines);
    V lo{10, 0, 10}, hi{-10, 0, -10};
    for (auto &a : lines) {
        lo.x = std::min(lo.x, a.p.x);
        lo.z = std::min(lo.z, a.p.z);
        hi.x = std::max(hi.x, a.p.x);
        hi.z = std::max(hi.z, a.p.z);
    }
    for (auto &a : lines)
        a.p = a.p - (hi + lo) * .5f;
    write("lines", lines);
    Cloud curve;
    for (int row = 0; row < rows * (segments + 1); row += segments + 1) {
        std::vector<float> dist(segments + 1);
        for (int i = 1; i <= segments; i++)
            dist[i] = dist[i - 1] + (lines[row + i].p - lines[row + i - 1].p).length();
        int count = int(std::ceil(dist[segments] / .1f - 1e-5f));
        if (count < 1 || count > 512)
            throw std::runtime_error("Invalid guide length");
        int seg = 1;
        for (int i = 0; i <= count; i++) {
            float s = dist[segments] * (float(i) / count);
            while (seg < segments && dist[seg] < s)
                seg++;
            float u = (s - dist[seg - 1]) / (dist[seg] - dist[seg - 1]);
            V a = lines[row + seg - 1].p, b = lines[row + seg].p;
            curve.push_back({a + (b - a) * u});
        }
    }
    sampler.primary(curve);
    write("curve", curve);
    return curve;
}
// OpenVDB tree traversal sorts by block before local voxel coordinates.
inline Cloud reduce(const Cloud &a) {
    std::map<std::array<int, 12>, std::pair<Particle, int>> cells;
    for (auto &q : a) {
        std::array<int, 12> key;
        int i = 0;
        for (int width : {4096, 128, 8, 1})
            for (float x : {q.p.x, q.p.y, q.p.z})
                key[i++] = int(std::floor(std::round(x * 10) / width));
        auto &[sum, n] = cells[key];
        sum.p = sum.p + q.p;
        sum.r += q.r;
        n++;
    }
    Cloud result;
    for (auto &entry : cells) {
        auto [q, n] = entry.second;
        q.p = q.p * (1.f / n);
        q.r /= n;
        result.push_back(q);
    }
    return result;
}

// Cloud Shape Generate (cloudshapegenerate1). Settings and a sampler define
// the guides, radii and scatter streams. The output callback receives named
// Cloud snapshots. passN is unscaled feedback state, shapeN is the reduced
// XYZR point set with its base clamped to Y=0 and lengths multiplied by ten.
// Only newborns may emit on the next pass. Shuffle the full population
// before gating. Fuse a copy for display, never the live feedback population.
template <class Sampler, class Output>
void generate(const Settings &cfg, Sampler &sampler, Output write) {
    Cloud curve = guides(cfg, sampler, write), base, cloud;
    auto rng = sampler.samples(0, 3 * curve.size());
    for (size_t i = 0; i < curve.size(); i++)
        for (int j = 0; j < 3; j++) {
            auto q = scatter(curve[i], rng[i].u[j], 1.5f);
            q.n = (q.p - curve[i].p).unit();
            base.push_back(q);
            cloud.push_back(scatter(q, rng[cloud.size()].u[0], .5f));
        }
    write("roots", base);
    write("secondary", cloud);
    for (int k = 0; k < cfg.passes; k++) {
        if (k)
            rng = sampler.samples(k, cloud.size());
        Cloud ordered, children;
        size_t freshIndex = 0;
        for (auto &a : rng) {
            auto q = cloud[a.rank];
            if (q.fresh && sampler.emit(a, freshIndex++))
                for (auto u : a.u) {
                    auto child = scatter(q, u, 1);
                    child.n = {0, 1, 0};
                    child.p.y += cfg.lift * q.r;
                    children.push_back(child);
                }
            q.fresh = false;
            ordered.push_back(q);
        }
        auto pass = std::to_string(k + 1);
        sampler.secondary(k, children);
        ordered.insert(ordered.end(), children.begin(), children.end());
        cloud.swap(ordered);
        write("pass" + pass, cloud);
        Cloud combined = base;
        combined.insert(combined.end(), cloud.begin(), cloud.end());
        auto out = reduce(combined);
        for (auto &q : out) {
            q.p.y = std::max(q.p.y, q.r);
            q.p = q.p * 10;
            q.r *= 10;
        }
        write("shape" + pass, out);
    }
}
} // namespace shape
