#pragma once
#include "XNoise4.hpp"

namespace billowy {
// State of the noise after one octave.
struct WarpStep {
    V position, gradient, warp;
    float raw, average;
};
constexpr int warpOctaves = 8;
// Matched reproduces Houdini. The comparator also runs the earlier versions.
enum class Schedule { Matched, Original, FixWOnly };
// First-pass Cloud Noise before the gain, gamma and max-layer operations.
// World XYZ and a layer index -> weighted scalar noise. Feed each 4D gradient
// into the next sample coordinates. Flow advection belongs to the caller. Also
// fills one step per octave if steps is given.
float fractal(const XNoise4 &basis, V p, float layer, float scale, float offset, float rough,
              WarpStep *steps = nullptr, Schedule mode = Schedule::Matched);
} // namespace billowy
