#pragma once
#include "Basic.hpp"
#include <array>

namespace basic {
Points legacyMountain(Points, Parameters);
struct Terrain {
    float element = 7, amplitude = 3, roughness = .4f, lacunarity = 2.01234f;
    int octaves = 8;
    bool raw = false;
};

// Read-only per-installation noise data. No Houdini runtime in the evaluator.
class Mountain {
    using Vector = std::array<float, 3>;
    using Curve = std::array<std::array<float, 2>, 51>;
    std::array<std::array<int32_t, 8192>, 4> permutation;
    std::array<std::array<float, 8200>, 3> gradients;
    Curve distribution, desired;
    Vector sample(Vector p) const;
    float remap(float v) const;

  public:
    explicit Mountain(const std::string &dir);
    float scalar(Vector p) const { return sample(p)[0]; }
    Vector noise(Vector xyz, const Terrain &settings) const;
    Points apply(Points points, const Terrain &settings) const;
};
} // namespace basic
