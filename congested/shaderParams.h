#pragma once

#ifdef __METAL_VERSION__
#include <metal_stdlib>
//using namespace metal;
#else
#include <simd/simd.h>
#endif

struct CloudUniforms
{
    vector_float2 res;
    float dens;
    float bump;
    vector_float4 cam;
    vector_float4 sun;
};

