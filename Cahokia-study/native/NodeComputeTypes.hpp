#pragma once

#ifdef __METAL_VERSION__
#include <metal_stdlib>
using namespace metal;

namespace nodecompute {
using Vec2 = float2;
using Vec4 = float4;
using IVec4 = int4;
using UVec2 = uint2;

constant constexpr unsigned leafVoxelCount = 512;
#else
#include <cstdint>
#include <simd/simd.h>

namespace nodecompute {
using Vec2 = simd_float2;
using Vec4 = simd_float4;
using IVec4 = simd_int4;
using UVec2 = simd_uint2;

constexpr unsigned leafVoxelCount = 512;
#endif

struct Box {
    IVec4 lo, size;
};

struct BillowyParams {
    Box density, sdf, history;
    Vec4 preset;
    float dx, reach;
    unsigned fine, firstLeaf;
};

struct WindParams {
    Box box;
    IVec4 plane;
};

struct SurfaceParams {
    float iso;
    int step;
};

struct BasisTable {
    int32_t perm[4][8192];
    float gradients[8200];
};

struct FlowTable {
    uint16_t axis[3][8192];
    float gradient[8192][9];
};

} // namespace nodecompute
