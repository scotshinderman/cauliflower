#ifndef CAHOKIA_LIGHTING_SETTINGS_H
#define CAHOKIA_LIGHTING_SETTINGS_H

#ifdef __METAL_VERSION__
#include <metal_stdlib>
using namespace metal;
namespace lighting {
#define LIGHTING_CONST constant constexpr
using Vec3 = float3;
using Vec4 = float4;
#else
#include <simd/simd.h>
namespace lighting {
#define LIGHTING_CONST constexpr
using Vec3 = simd_float3;
using Vec4 = simd_float4;
#endif

// Basic Billowy uses the same aligned crop for dense and sparse previews.
LIGHTING_CONST int cropX = 864, cropY = 540, cropZ = 544;
LIGHTING_CONST int startX = -cropX / 2, startY = -120, startZ = -cropZ / 2;
LIGHTING_CONST int biasX = 512, biasY = 128, biasZ = 384;
LIGHTING_CONST float spacing = .48f;
LIGHTING_CONST int brick = 8;
LIGHTING_CONST unsigned pagesX = 128, pagesY = 80, pagesZ = 96;
LIGHTING_CONST unsigned pageRows = pagesX * pagesY, pageCount = pageRows * pagesZ;
LIGHTING_CONST unsigned tile = brick + 1; // positive interpolation halo
LIGHTING_CONST unsigned tileVolume = tile * tile * tile;
LIGHTING_CONST unsigned tilesAcross = 64, tilesPerLayer = tilesAcross * tilesAcross;
LIGHTING_CONST unsigned atlasWidth = tilesAcross * tile;
static_assert((startX + biasX) % brick == 0 && (startY + biasY) % brick == 0 &&
                  (startZ + biasZ) % brick == 0,
              "Crop must begin on brick boundaries");

enum Sampling : unsigned {
    guideSun = 1,
    ratioShadow = 2,
    shortShadow = 4,
    learnSpatial = 8,
    useSpatial = 16,
    diagnoseShadows = 32,
    deepGuide = 64,
    useDiffusion = 128
};

LIGHTING_CONST unsigned guideWidth = 48, guideBins = 24, guideSlots = 4;
LIGHTING_CONST unsigned explicitBounces = 8;
LIGHTING_CONST int cellWidth = 4, cellsAcross = brick / cellWidth;
LIGHTING_CONST unsigned cellsPerBrick = cellsAcross * cellsAcross * cellsAcross;
LIGHTING_CONST unsigned directions = 26; // all nonzero offsets in a 3x3x3 stencil
static_assert(brick % cellWidth == 0 && cropX % cellWidth == 0 && cropY % cellWidth == 0 &&
                  cropZ % cellWidth == 0,
              "Incomplete diffusion cell");

#undef LIGHTING_CONST
struct TraceConfig {
    Vec4 span; // grid dimensions and extinction per voxel
    unsigned width, height, first, count, iterations, viewer, ground;
    float zoom;
    Vec4 right, up, eye;
    unsigned sampling;
    Vec4 sunDirection, sunColor;
};

struct Walk {
    Vec3 p, d, shadow;
    float sun, pending, weight;
    unsigned rng, pixel, order;
    float indirect;
    unsigned shadowHits;
};

struct ShadowPair {
    Vec4 primary, replica; // orders 1, 2–4, 5–16 and 17+
    unsigned otherRng;
};

struct GuideSample {
    unsigned key; // zero if the path never reached this continuation
    float prefix;
};

struct DiffuseCell {
    Vec4 light; // mean radiance and directional flux toward the source
    float escape;
};

struct Medium {
    Vec4 transmission; // half step by link length, then direct illumination
    float escape;
};
} // namespace lighting

struct Settings {
    lighting::Vec4 corner, span, steps, right, up, eye, sunDirection, sunColor;
};

#endif
