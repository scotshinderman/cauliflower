#pragma once
#include "NodeComputeTypes.hpp"
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <optional>
#include <simd/simd.h>
#include <stdexcept>
#include <string>

namespace billowy {
using F3 = simd_float3;
// Zero phase only. The scalar columns of each lattice Jacobian supply
// three gradient fields. Interpolate the corner dot products in XYZ order.
class Flow : public nodecompute::FlowTable {
  public:
    explicit Flow(const char *path) {
        std::ifstream in(path, std::ios::binary);
        char magic[8];
        in.read(magic, 8);
        in.read(reinterpret_cast<char *>(axis), sizeof axis);
        in.read(reinterpret_cast<char *>(gradient), sizeof gradient);
        if (!in || std::string(magic, 8) != "FLOW3D01" || in.peek() != EOF)
            throw std::runtime_error("Invalid flow basis");
        for (auto &a : axis)
            for (auto k : a)
                if (k >= 8192)
                    throw std::runtime_error("Bad flow index");
        for (auto &g : gradient)
            for (float x : g)
                if (!std::isfinite(x))
                    throw std::runtime_error("Bad flow gradient");
    }
    F3 noise(F3 p) const {
        F3 cell = __builtin_elementwise_floor(p), f = p - cell;
        auto i = __builtin_convertvector(cell, simd_int3);
        F3 t = f * f * (3 - 2 * f);
        F3 c[8];
        for (int k = 0; k < 8; k++) {
            int x = k & 1, y = (k >> 1) & 1, z = k >> 2;
            int h =
                axis[0][(i.x + x) & 8191] ^ axis[1][(i.y + y) & 8191] ^ axis[2][(i.z + z) & 8191];
            auto g = gradient[h];
            c[k] = (f.x - x) * F3{g[0], g[1], g[2]} + (f.y - y) * F3{g[3], g[4], g[5]} +
                   (f.z - z) * F3{g[6], g[7], g[8]};
        }
        for (int a = 0; a < 3; a++)
            for (int k = 0; k < (4 >> a); k++)
                c[k] = c[2 * k] + t[a] * (c[2 * k + 1] - c[2 * k]);
        return c[0] + .5f;
    }
    // The point/volume VOP includes a final filter term after its six
    // requested iterations. With these settings its blend weight is one
    // times the next octave amplitude. No internal domain advection.
    // World XYZ -> summed XYZ offset for sampling the coarse noise field.
    // The trace gets each scaled term and running total. The wisps use noise()
    // directly with their own schedule and convert to voxel backtraces.
    template <class Trace> F3 displacement(F3 p, float scale, float amplitude, Trace trace) const {
        F3 q = p * (1.f / (2 * scale)), sum = {};
        float weight = 1;
        for (int j = 0; j < 7; j++) {
            F3 contribution = weight * (noise(q) - .5f);
            sum += contribution;
            trace(j, contribution * (7 * amplitude), sum * (7 * amplitude));
            q *= 2;
            weight *= .1f;
        }
        return sum * (7 * amplitude);
    }
};

inline const Flow *selectedFlow() {
    static const auto basis = []() -> std::optional<Flow> {
        if (auto path = std::getenv("CAHOKIA_FLOW_BASIS"); path && *path)
            return std::optional<Flow>(std::in_place, path);
        return std::nullopt;
    }();
    return basis ? &*basis : nullptr;
}
} // namespace billowy
