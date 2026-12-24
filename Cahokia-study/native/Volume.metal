// Density lookup and ray helpers for the preview and the path tracer.
#pragma once
#include "LightingSettings.h"
using namespace lighting;

// Set when a pipeline is built. False reads a plain 3D texture. True reads 8^3
// blocks packed in an atlas, found through a page table.
constant bool sparseDensity [[function_constant(0)]];

constant constexpr float cloudG = .877f;
constexpr sampler linearVolume(coord::normalized, address::clamp_to_edge, filter::linear);

// The camera crop starts on block boundaries of the page table.
constant int3 cropPage = int3(startX + biasX, startY + biasY, startZ + biasZ) / brick;
constant int3 cropSize = int3(cropX, cropY, cropZ);
inline int3 pageAt(uint i) {
    return int3(i / (pagesY * pagesZ), (i / pagesZ) % pagesY, i % pagesZ);
}
inline int pageIndex(int3 b) { return (b.x * pagesY + b.y) * pagesZ + b.z; }
// The extra positive face, edges and corner let the texture unit interpolate
// through block boundaries. Page zero always means vacuum.
inline uint3 atlasBase(uint id) {
    return uint3(id % tilesAcross, (id / tilesAcross) % tilesAcross, id / tilesPerLayer) * tile;
}

// Positions run from 0 to 1 across the grid.
struct Density {
    texture3d<float> voxels;
    device const int *pages; // Only sparse density reads this.

    float sampleAtlas(float3 uv) const {
        float3 p = clamp(uv * float3(cropSize) - .5f, 0.f, float3(cropSize - 1)) +
                   float3(cropPage * brick);
        int3 b = int3(p) / brick;
        int id = pages[pageIndex(b)] - 1;
        if (id < 0)
            return 0;
        float3 texel = float3(atlasBase(id)) + (p - float3(b * brick)) + .5f;
        float3 size = float3(voxels.get_width(), voxels.get_height(), voxels.get_depth());
        return voxels.sample(linearVolume, texel / size).x;
    }
    float sample(float3 uv) const {
        return sparseDensity ? sampleAtlas(uv) : voxels.sample(linearVolume, uv).x;
    }
};

// Ray-box entry and exit in world units, relative to the lower grid corner.
inline float2 interval(float3 o, float3 d, float3 span) {
    float2 t = float2(0, INFINITY);
    for (uint a = 0; a < 3; ++a) {
        if (abs(d[a]) < 1e-8f) {
            if (o[a] < 0 || o[a] > span[a])
                return float2(1, 0);
        } else {
            float p = -o[a] / d[a], q = (span[a] - o[a]) / d[a];
            t = float2(max(t.x, min(p, q)), min(t.y, max(p, q)));
        }
    }
    return t;
}
inline float phase(float mu, float g) {
    return (1 - g * g) / (4 * M_PI_F * pow(1 + g * g - 2 * g * mu, 1.5f));
}

inline float3 studioSun() { return normalize(float3(-.2717, .7660, .5826)); }
inline void studioRay(float2 xy, float3 span, thread float3 &o, thread float3 &d) {
    // Fixed perspective camera from the WDAS cloud scene, in its coordinates.
    float3 eye = float3(648.064, -82.473, -63.856);
    float3 f = normalize(float3(6.021, 100.043, -43.679) - eye);
    float3 right = normalize(cross(f, float3(.273, .962, -.009)));
    float3 up = cross(right, f);
    d = normalize(f + tan(.5f * (54.43f * M_PI_F / 180.f)) *
                          ((2 * xy.x - 1) * right + (1 - 2 * xy.y) * (180.f / 333) * up));
    // Viewer axes are -Z,Y,X. Match sigma_t=4 by scaling world lengths.
    float3 delta = eye - float3(-24.5, 175.5, -103) * .416666667f;
    o = float3(-delta.z, delta.y, delta.x) * (4.f / 1.62f) + .5f * span;
    d = float3(-d.z, d.y, d.x);
}
