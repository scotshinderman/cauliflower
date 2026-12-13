#pragma once
#include "Shoulder.hpp"
#include "Surface.hpp"
#include <iostream>

namespace fs = std::filesystem;
namespace lobes {
constexpr unsigned N = 256;
constexpr float spacing = 2, radius = 100, center = 192, RH = .90f;
using Buf = id<MTLBuffer>;
inline float *data(Buf b) { return static_cast<float *>(b.contents); }
inline surface::Options geometry(unsigned g) { return {g, .5f, 1.3f, .76f, .13f, .72f, .19f, .78f, 8}; }

// The construction uses Y up. The MAC grid is Z up and the camera faces
// positive Y. Sample the same ordered union and half-voxel density ramp.
inline void initialize(float *field, Shoulder *solver, int second = 0) {
    surface::Tree tree(geometry(solver ? 2 : 4));
    if (!solver)
        tree.pose(second / 60.f, 2);
    constexpr float ramp = .65f * spacing / radius;
    const unsigned nz = solver ? solver->grid.size.z : N;
    for (unsigned z = 0; z < nz; ++z)
        for (unsigned y = 0; y < N; ++y)
            for (unsigned x = 0; x < N; ++x) {
                unsigned i = x + N * (y + N * z);
                surface::V q = {(x + .5f) * spacing - 256, (z + .5f) * spacing - center,
                                256 - (y + .5f) * spacing};
                q /= radius;
                float f = std::clamp(.5f + .5f * tree.depth(q, tree.balls.size()) / ramp, 0.f, 1.f);
                f = f * f * (3 - 2 * f);
                field[i] = f;
                if (!solver)
                    continue;
                // A shared warm core with smoothly overlapping lobe anomalies.
                // Temperature supplements reach their maxima at child centers.
                float anomaly = .65f;
                if (f > 0)
                    for (unsigned j = 1; j < tree.balls.size(); ++j) {
                        auto b = tree.balls[j];
                        auto d = (q - b.xyz) / b.w;
                        float strength = .55f + .8f * float((j * 2654435761u) >> 16) / 65536.f;
                        anomaly = std::max(anomaly, .65f + strength * std::exp(-simd_dot(d, d)));
                    }
                float temp = f * anomaly;
                float sat = .016f * std::exp(-(z + .5f) * spacing / 1500.f);
                float vapor = f > 0 ? sat * std::exp(.06f * temp) : RH * sat;
                float liquid = Shoulder::liquidScale * f;
                data(solver->buoyancy)[i] = 9.81f * (temp / 300.f + .61f * (vapor - RH * sat) - liquid);
                if (solver->moist) {
                    data(solver->theta)[i] = temp - 2490.f * liquid;
                    data(solver->water)[i] = vapor + liquid;
                    data(solver->liquid)[i] = liquid;
                }
            }
}
} // namespace lobes
