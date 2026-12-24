#include "Warp.hpp"
#include <cmath>

namespace billowy {
float fractal(const XNoise4 &basis, V p, float layer, float scale, float offset, float rough,
              WarpStep *steps, Schedule mode) {
#pragma clang fp contract(off)
    // Houdini promotes the 3D offset and final droop term to 4D with w=1,
    // even when their xyz values are zero. They bracket the frequency multiply.
    V origin = p - offset * scale;
    origin.w = layer - 1;
    V freq = V{1, 1, 1, 1} / scale;
    freq.w = 1;
    V q = p / scale - offset;
    q.w = layer;
    V warp = {};
    float result = 0, weight = 1, sum = 0;
    for (int i = 0; i < warpOctaves; i++) {
        V pos;
        if (mode != Schedule::Matched) {
            pos = q + warp;
            if (mode == Schedule::FixWOnly)
                pos.w = (layer - 1) * freq.w + warp.w + 1;
        } else {
            pos = origin * freq + warp;
            pos.w += 1;
        }
        auto s = basis(pos);
        float v = .5f + 2 * (s.value - .5f);
        result += weight * v;
        sum += weight;
        weight *= rough;
        if (mode != Schedule::Matched) {
            warp += 1.3f * std::sqrt(weight) * s.gradient;
            q *= 2.01234f;
        } else {
            warp += s.gradient * .65f * std::sqrt(weight) * 2;
        }
        freq *= 2.01234f;
        if (steps)
            steps[i] = {pos, s.gradient, warp, s.value, result / sum};
    }
    return result / sum;
}
} // namespace billowy
