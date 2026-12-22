#pragma once
#include "Cloud.hpp"
namespace basic {
// Point exchange format for Mountain and VDB from Particles. Each text row
// stores world-space P.x P.y P.z and pscale (sphere radius), all float32.
struct Sphere {
    float x, y, z, r;
};
using Points = std::vector<Sphere>;
struct Parameters {
    int seed = 14677, generations = 3;
    float amplitude = 3, element = 7, radiusScale = 1;
};
Points generate(Parameters);
Points mountain(Points, Parameters);
Points readPoints(const std::string &);
cloud::Image spheres(const Points &, bool top);
struct Pair {
    cloud::Image reference, native;
    std::string stats;
};
Pair compare(int stage, bool isolate, bool top, Parameters, const std::string &directory,
             cloud::Renderer &);
Pair compareFog(const Points &, const std::string &, float, bool, cloud::Renderer &);
std::string checkFog(const Points &, const std::string &, float);
} // namespace basic
