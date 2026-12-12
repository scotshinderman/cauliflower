#pragma once
#include "Compute.hpp"
#include <simd/simd.h>
#include <array>
#include <vector>

struct GridLevel {
    simd_uint4 size;
    simd_float4 inv;
    float inverseScaleHeight = 0; // 1/m; zero selects uniform reference density
};
struct PressureLevel {
    GridLevel grid;
    id<MTLBuffer> p, temp, rhs, residual;
};
struct ProjectionStats {
    unsigned cycles;
    double relativeResidual, peakDivergence;
};
// Faces are shared float32 MAC buffers with matching periodic copies and zero wall flux.
ProjectionStats project(Compute &gpu, GridLevel grid, std::array<id<MTLBuffer>,3> faces);
