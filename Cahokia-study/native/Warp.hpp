#pragma once
#include "XNoise4.hpp"

namespace billowy {
// First-pass Cloud Noise before the gain, gamma and max-layer operations.
// Flow advection belongs to the caller. Trace is compiled out for normal use.
struct WarpStep {
    V position, gradient, warp;
    float raw, average;
};
enum class Schedule { Matched, Original, FixWOnly };
// World XYZ and a layer index -> weighted scalar noise. Feed each 4D
// gradient into the next sample coordinates. The optional trace receives
// one WarpStep per octave, before the caller shapes or combines layers.
template <Schedule Mode = Schedule::Matched, class Record>
inline float fractal(const XNoise4 &basis, V p, float layer, float scale, float offset, float rough,
                     Record record) {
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
    for (int i = 0; i < 8; i++) {
        V pos;
        if constexpr (Mode != Schedule::Matched) {
            pos = q + warp;
            if constexpr (Mode == Schedule::FixWOnly)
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
        if constexpr (Mode != Schedule::Matched) {
            warp += 1.3f * std::sqrt(weight) * s.gradient;
            q *= 2.01234f;
        } else {
            warp += s.gradient * .65f * std::sqrt(weight) * 2;
        }
        freq *= 2.01234f;
        record(i, WarpStep{pos, s.gradient, warp, s.value, result / sum});
    }
    return result / sum;
}
} // namespace billowy
