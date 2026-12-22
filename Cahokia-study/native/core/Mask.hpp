#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>

namespace cut {
inline float ramp(float x) {
    x = std::clamp(x, 0.f, 1.f);
    return x * x * (3 - 2 * x);
}

// 3D simplex gradient noise. Integer hashes keep the field deterministic.
inline float corner(int i, int j, int k, float x, float y, float z) {
    float a = .6f - x * x - y * y - z * z;
    if (a <= 0)
        return 0;
    uint32_t h = i * 0x85ebca6bu + j * 0xc2b2ae35u + k * 0x9e3779b9u;
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    float u = h % 3 == 0 ? y : x, v = h % 3 == 2 ? y : z;
    return a * a * a * a * ((h & 8 ? -u : u) + (h & 16 ? -v : v));
}
inline float simplex(float x, float y, float z) {
    float skew = (x + y + z) / 3;
    int i = floorf(x + skew), j = floorf(y + skew), k = floorf(z + skew);
    float s = (i + j + k) / 6.f;
    x += s - i;
    y += s - j;
    z += s - k;
    int a = (x >= y) + (x >= z), b = (y > x) + (y >= z), c = 3 - a - b;
    auto middle = [&](int n) {
        int p = a >= n, q = b >= n, r = c >= n;
        float t = (3 - n) / 6.f;
        return corner(i + p, j + q, k + r, x - p + t, y - q + t, z - r + t);
    };
    return 32 * (corner(i, j, k, x, y, z) + middle(2) + middle(1) +
                 corner(i + 1, j + 1, k + 1, x - .5f, y - .5f, z - .5f));
}
// Displace only the extraction boundary, never the Disney sample coordinates.
// Inverted absolute noise makes broad convex patches separated by narrow folds.
inline float shift(float x, float y, float z, float width) {
    float sum = 0, weight = 1;
    for (int k = 0; k < 4; k++) {
        float n = simplex(x / width, y / width, z / width);
        sum += weight * (.29f - std::abs(n));
        width *= .49f;
        weight *= .49f;
        float old = x;
        x = y + 13;
        y = z - 4;
        z = old + 7;
    }
    return std::clamp(sum, -1.f, .65f);
}
} // namespace cut
