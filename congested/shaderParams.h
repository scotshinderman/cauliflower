#pragma once

#ifdef __METAL_VERSION__
#include <metal_stdlib>
#else
#include <simd/simd.h>
#endif

struct CloudUniforms {
    vector_float2 res;    // output size in pixels
    float  time;   // seconds, drives the camera orbit
    float  dens;   // extinction coefficient inside the cloud (per world unit)
    vector_float4 cam;    // x = yaw (rad), y = pitch (rad), z = distance from origin
    vector_float4 sun;    // xyz = direction TO the sun, w = noise octave count
    float  bump;   // height of the largest bumps (world units)
};
