#include "Basic.hpp"
#include "Simplex.hpp"
#include "Mountain.hpp"
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <random>
#include <set>
#include <stdexcept>
#include <string>

namespace basic {
Points readPoints(const std::string &path) {
    std::ifstream in(path);
    Sphere p;
    Points pts;
    while (in >> p.x >> p.y >> p.z >> p.r)
        pts.push_back(p);
    if (pts.empty() || !in.eof())
        throw std::runtime_error("Invalid Houdini particle capture: " + path);
    return pts;
}

namespace {
// This preset models the two distorted longitudinal guides of the mediocris
// asset. Its scatter and noise are independent of Houdini's random sequence.
struct Scatter {
    std::mt19937 rng;
    float random() { return (rng() >> 8) * (1.f / 16777216.f); }
    Sphere scatter(Sphere p, float reach) {
        float a, b, c;
        do {
            a = 2 * random() - 1;
            b = 2 * random() - 1;
            c = 2 * random() - 1;
        } while (a * a + b * b + c * c > 1);
        float d = reach * p.r;
        return {p.x + a * d, p.y + b * d, p.z + c * d, p.r};
    }
};
Points reduce(const Points &in) {
    // Point Cloud Reduce operates before floor flattening. Retain one
    // representative per occupied unit cell (0.1 before the 10x scale).
    std::set<std::array<int, 3>> used;
    Points out;
    for (auto p : in) {
        if (used.insert({int(round(p.x)), int(round(p.y)), int(round(p.z))}).second)
            out.push_back(p);
    }
    return out;
}
float terrain(const Sphere &p, float size, float phase) {
    // Hybrid multifractal terrain. Each octave's local noise controls the
    // next octave's amplitude. Phase decorrelates the two displaced axes.
    float sum = 0, weight = 1, norm = 1;
    for (int i = 0; i < 8; i++) {
        float n = noise::simplex(p.x / size + phase, p.y / size, p.z / size - phase);
        sum += weight * n;
        if (i)
            norm += weight * weight;
        weight *= .4f * (1 + n);
        size /= 2.01234f;
    }
    return std::tanh(1.95f * sum / std::sqrt(norm));
}
} // namespace
// Basic HIP comparison window only. Map its preset and seed to a reduced
// list of spheres in scene units. The graph loads shape-probe results, and
// the independent generator uses shape::generate in ShapeGeometry.cpp.
Points generate(Parameters settings) {
    Scatter random{std::mt19937(unsigned(settings.seed))};
    Points roots;
    for (int row : {-1, 1})
        for (int i = 0; i < 24; i++) {
            float x = (i / 23.f - .5f) * 22.6f;
            float z = 1.3f * row + .86f * std::cos(.21f * x + .67f) - .05f * x;
            float r = std::clamp(1.55f + .78f * noise::simplex(x * .87f, z, settings.seed * .31f),
                                 1.f, 2.f);
            for (int j = 0; j < 3; j++)
                roots.push_back(random.scatter({x, 0, z, r}, 1.5f));
        }
    Points all = roots, front;
    if (settings.generations > 0)
        for (auto p : roots)
            front.push_back(random.scatter(p, .5f));
    all.insert(all.end(), front.begin(), front.end());
    // Only newborns can seed the next pass. Five children are emitted by
    // roughly one parent in five, then pushed up by their radius.
    for (int g = 0; g < settings.generations; g++) {
        Points next;
        for (auto p : front) {
            if (random.random() >= .2f)
                continue;
            for (int n = 0; n < 5; n++) {
                auto q = random.scatter(p, 1.f);
                q.y += p.r;
                q.r *= 1 + .25f * noise::simplex(q.x * 2, q.y * 2, q.z * 2 + settings.seed);
                next.push_back(q);
            }
        }
        front = reduce(next);
        all.insert(all.end(), front.begin(), front.end());
    }
    all = reduce(all);
    for (auto &p : all)
        p.y = std::max(p.y, p.r);
    return all;
}
Points legacyMountain(Points pts, Parameters settings) {
    for (auto &p : pts) {
        auto rest = p;
        p.x += settings.amplitude * terrain(rest, settings.element, 11.3f);
        p.z += settings.amplitude * terrain(rest, settings.element, 23.7f);
    }
    return pts;
}

Points mountain(Points pts, Parameters settings) {
    // Use the same evaluator for headless and interactive callers. Keep the
    // earlier approximation available on machines without calibration data.
    namespace fs = std::filesystem;
    const char *home = std::getenv("HOME");
    const char *overrideDir = std::getenv("CAHOKIA_NOISE");
    fs::path dir = overrideDir
                       ? fs::path(overrideDir)
                       : fs::path(home ? home : ".") / "Downloads/Cahokia-study/Mountain/reference";
    if (!overrideDir && !fs::exists(dir / "basis.bin"))
        return legacyMountain(std::move(pts), settings);
    return Mountain(dir.string()).apply(std::move(pts), {settings.element, settings.amplitude});
}
} // namespace basic
