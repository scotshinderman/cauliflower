#pragma once
#include <simd/simd.h>
#include <cmath>
#include <algorithm>
#include <vector>
#include <cstdint>
// A bank and four rising clusters define the layout. Child spheres are
// attached inside the parent so three generations share a continuous core.
static std::vector<simd_float4> generatePoints(std::vector<unsigned> *roots = nullptr) {
    uint32_t state = 731;
    auto random01 = [&]() {
        state = 1664525u * state + 1013904223u;
        return float(state >> 8) * (1.f / 16777216.f);
    };
    std::vector<simd_float4> pts;
    auto add = [&](float x, float y, float z, float radius) {
        pts.push_back(simd_float4{x, std::max(radius - .5f, y), z, radius});
    };
    for (int i = 0; i < 11; ++i)
        for (int j = 0; j < 3; ++j) {
            float r = 1.45f + .65f * random01();
            add(-13.f + 2.77f * i + .65f * random01(), r - .5f, 3.f * (j - 1) + random01(), r);
        }
    auto tower = [&](simd_float3 root, simd_float3 tip, float r, int count) {
        for (int k = 0; k < count; k++) {
            float t = float(k) / (count - 1);
            simd_float3 p = root + (tip - root) * t;
            add(p.x + .68f * (random01() - .5f), p.y, p.z + .9f * (random01() - .5f),
                r * (1 - .18f * t + .11f * random01()));
        }
    };
    tower(simd_float3{4, 2, 1}, simd_float3{5, 10.5f, 0}, 3.35f, 5);
    tower(simd_float3{1, 2, 3}, simd_float3{-.85f, 6.55f, 5.1f}, 2.6f, 4);
    tower(simd_float3{11, 2, 1}, simd_float3{12.5f, 5.2f, -1.5f}, 2.45f, 3);
    tower(simd_float3{-9, 1.7f, 0}, simd_float3{-8, 4.25f, -1.4f}, 1.95f, 3);
    if (roots)
        for (unsigned i = 0; i < pts.size(); ++i)
            roots->push_back(i);
    size_t first = 0;
    for (int level = 0; level < 3; ++level) {
        size_t end = pts.size();
        for (size_t i = first; i < end; ++i) {
            auto p = pts[i];
            for (int j = 0; j < (level == 2 ? 1 : 2); ++j) {
                float angle = random01() * 6.2831853f;
                float y = 1.55f * random01() - .57f;
                float h = std::sqrt(1 - y * y);
                float r = p.w * (.43f + .19f * random01());
                float offset = p.w * (.68f + .17f * random01());
                if (roots)
                    roots->push_back((*roots)[i]);
                add(p.x + offset * h * std::cos(angle), p.y + offset * y,
                    p.z + offset * h * std::sin(angle), r);
            }
        }
        first = end;
    }
    return pts;
}
