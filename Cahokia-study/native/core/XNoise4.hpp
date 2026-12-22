#pragma once
#include "NodeComputeTypes.hpp"
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <optional>
#include <simd/simd.h>
#include <stdexcept>

namespace billowy {
using V = simd_float4;
using I = simd_int4;
struct Sample {
    float value;
    V gradient;
};

// Local HDK lookup data shared with Mountain. Only the first gradient
// channel is needed for scalar noise. No Houdini libraries at runtime.
class XNoise4 : public nodecompute::BasisTable {
  public:
    explicit XNoise4(const char *file) {
        std::ifstream in(file, std::ios::binary | std::ios::ate);
        if (in.tellg() != std::streamoff(sizeof perm + 3 * sizeof gradients))
            throw std::runtime_error("Expected Mountain reference/basis.bin");
        in.seekg(0);
        in.read(reinterpret_cast<char *>(perm), sizeof perm);
        in.read(reinterpret_cast<char *>(gradients), sizeof gradients);
        if (!in)
            throw std::runtime_error("Incomplete XNoise data");
        for (auto &row : perm)
            for (int i : row)
                if (i < 0 || i >= 8192)
                    throw std::runtime_error("Bad permutation");
        for (float g : gradients)
            if (!std::isfinite(g))
                throw std::runtime_error("Bad gradient");
    }

    // Inputs in noise space. Return the raw VEX value and its derivative
    // with respect to the original four coordinates, before efit.
    Sample operator()(V p) const {
#pragma clang fp contract(off)
        constexpr float stretch = -.1381966011250105f, squish = .30901699437494745f;
        p *= 1.25f;
        auto sum = [](V x) { return x.x + x.y + x.z + x.w; };
        V lattice = p + stretch * sum(p);
        V floorCell = __builtin_elementwise_floor(lattice);
        I cell = __builtin_convertvector(floorCell, I);
        V base = p - (floorCell + squish * sum(floorCell));
        V f = lattice - floorCell;
        float height = sum(f);
        // Reflect the upper two regions to reuse the lower-region stencils.
        bool upper = height > 2;
        if (upper) {
            height = 4 - height;
            f = 1 - f;
        }
        int order[] = {0, 1, 2, 3};
        // Stable insertion sort on four axes, no allocation in the voxel loop.
        for (int i = 1; i < 4; i++) {
            int j = i;
            while (j && f[i] > f[order[j - 1]]) {
                order[j] = order[j - 1];
                --j;
            }
            order[j] = i;
        }
        auto unit = [](int axis) {
            I k = {};
            k[axis] = 1;
            return k;
        };
        I a = unit(order[0]), b = unit(order[1]), c = unit(order[2]), d = unit(order[3]);
        float value = 0;
        V derivative = {};
        auto add = [&](I k) {
            if (upper)
                k = 1 - k;
            V offset = __builtin_convertvector(k, V);
            V x = base - offset - squish * sum(offset);
            float r = 2 - x.x * x.x - x.y * x.y - x.z * x.z - x.w * x.w;
            if (r <= 0)
                return;
            I index = (cell + k) & 8191;
            int h = perm[0][index.x] ^ perm[1][index.y] ^ perm[2][index.z] ^ perm[3][index.w];
            V g = {gradients[h], gradients[h + 1], gradients[h + 2], gradients[h + 3]};
            float dot = sum(g * x), r2 = r * r;
            value += r2 * r2 * dot;
            derivative += r2 * r * (r * g - 8 * dot * x);
        };
        // Four axial vertices, then either the origin or the six pairs.
        // The three exterior contributors depend on the two nearest vertices.
        add(a);
        add(b);
        add(c);
        add(d);
        if (height <= 1) {
            add(I{});
            if (1 - height > f[order[1]]) {
                add(a - b);
                add(a - c);
                add(a - d);
            } else {
                add(a + b);
                add(a + b - c);
                add(a + b - d);
            }
        } else {
            add(a + b);
            add(a + c);
            add(a + d);
            add(b + c);
            add(b + d);
            add(c + d);
            if (2 - height > f[order[0]]) {
                add(I{});
                add(a + b - c);
                add(a + b - d);
            } else if (2 - height < f[order[2]]) {
                add(2 * a);
                add(a + b + c);
                add(a + b + c - d);
            } else {
                add(2 * a);
                add(a + b - c);
                add(a + b - d);
            }
        }
        return {.5f + value / 12, derivative * (1.25f / 12)};
    }
};

// Read once per CLI process. No implicit dependency on a Downloads folder.
inline const XNoise4 *selectedBasis() {
    static const auto basis = []() -> std::optional<XNoise4> {
        if (auto path = std::getenv("CAHOKIA_XNOISE_BASIS"); path && *path)
            return std::optional<XNoise4>(std::in_place, path);
        return std::nullopt;
    }();
    return basis ? &*basis : nullptr;
}
} // namespace billowy
