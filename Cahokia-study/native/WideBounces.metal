// Wider bounces for light that has already scattered many times.
//
// Droplets scatter light strongly forward, so one bounce barely turns it. After
// wideAfter bounces this uses fewer, fully random bounces instead. It thins the
// cloud to match, so light still travels about as far before it forgets its
// direction. Images get slightly darker, by 1 to 2 percent on seed 10.
#pragma once
#include "Volume.metal"

// Set when a pipeline is built. False compiles this out of the tracer.
constant bool wideBounces [[function_constant(1)]];

constant constexpr uint wideAfter = 16;
constant constexpr float wideDensity = 1 - cloudG; // share of the real density
constant constexpr float widePhase = 1 / (4 * M_PI_F);

inline bool isWide(uint order) { return wideBounces && order >= wideAfter; }
// A uniform direction from two random numbers between 0 and 1.
inline float3 wideDirection(float u, float v) {
    float z = 2 * u - 1, a = 2 * M_PI_F * v;
    return float3(sqrt(1 - z * z) * float2(cos(a), sin(a)), z);
}
