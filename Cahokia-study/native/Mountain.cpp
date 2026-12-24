#include "Mountain.hpp"
#include <algorithm>
#include <cmath>
#include <fstream>
#include <stdexcept>

namespace basic {
Mountain::Mountain(const std::string &dir) {
    std::ifstream in(dir + "/basis.bin", std::ios::binary);
    in.read(reinterpret_cast<char *>(permutation.data()), sizeof(permutation));
    in.read(reinterpret_cast<char *>(gradients.data()), sizeof(gradients));
    if (!in || in.peek() != EOF)
        throw std::runtime_error("Expected a 229472-byte HDK XNoise buffer");
    for (auto &table : permutation)
        for (auto i : table)
            if (i < 0 || i >= 8192)
                throw std::runtime_error("Invalid noise index");
    for (auto &table : gradients)
        for (auto v : table)
            if (!std::isfinite(v))
                throw std::runtime_error("Nonfinite noise data");
    auto curve = [&](const char *name, Curve &data) {
        std::ifstream f(dir + "/" + name);
        float x = -1, y = -1;
        for (auto &pair : data) {
            if (!(f >> pair[0] >> pair[1]) || !(pair[0] > x && pair[1] >= y))
                throw std::runtime_error(std::string("Invalid distribution: ") + name);
            x = pair[0];
            y = pair[1];
        }
    };
    curve("NOISE_TYPE_CDF.txt", distribution);
    curve("DESIRED_CDF.txt", desired);
}

// 3D OpenSimplex in stretched lattice coordinates. The cell is split into
// two corner tetrahedra and a central octahedron. Accumulate the vertices
// of the containing polyhedron and its two nearest exterior contributors.
Mountain::Vector Mountain::sample(Vector p) const {
    using I = std::array<int, 3>;
    for (float &a : p)
        a *= 1.25f;
    float stretch = -(p[0] + p[1] + p[2]) * (1.f / 6);
    I cell{};
    Vector f{}, base{}, sum{};
    for (int i = 0; i < 3; i++) {
        float u = p[i] + stretch;
        // Leave room for the three-cell sum in the inverse transform.
        if (!(std::abs(u) < 6e8f))
            throw std::runtime_error("Noise coordinates out of range");
        cell[i] = int(std::floor(u));
        f[i] = u - cell[i];
    }
    float unskew = (cell[0] + cell[1] + cell[2]) * (1.f / 3);
    for (int i = 0; i < 3; i++)
        base[i] = p[i] - (cell[i] + unskew);
    auto add = [&](I corner) {
        float s = (corner[0] + corner[1] + corner[2]) * (1.f / 3);
        Vector d;
        int index = 0;
        for (int i = 0; i < 3; i++) {
            d[i] = (base[i] - corner[i]) - s;
            index ^= permutation[i][(cell[i] + corner[i]) & 8191];
        }
        float a = 2 - (d[0] * d[0] + d[1] * d[1] + d[2] * d[2]);
        if (a <= 0)
            return;
        a *= a;
        for (int i = 0; i < 3; i++) {
            const auto *g = gradients[i].data() + index;
            sum[i] += a * a * (g[0] * d[0] + g[1] * d[1] + g[2] * d[2]);
        }
    };
    constexpr I corners[] = {{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1},
                             {1, 1, 0}, {1, 0, 1}, {0, 1, 1}, {1, 1, 1}};
    float height = f[0] + f[1] + f[2];
    if (height <= 1 || height >= 2) {
        bool far = height >= 2;
        for (int i = far ? 4 : 0; i < (far ? 8 : 4); i++)
            add(corners[i]);
        // Reflect the far tetrahedron to reuse the same barycentric test.
        if (far)
            for (float &v : f)
                v = 1 - v;
        auto extra = [&](I v) {
            if (far)
                for (int &x : v)
                    x = 1 - x;
            add(v);
        };
        I axes = {0, 1, 2};
        std::stable_sort(axes.begin(), axes.end(), [&](int a, int b) { return f[a] > f[b]; });
        auto [x, y, z] = axes;
        I v{};
        v[x] = 1;
        if ((far ? height - 2 : 1 - height) > f[y]) {
            v[y] = -1;
            extra(v);
            v[y] = 0;
            v[z] = -1;
            extra(v);
        } else {
            v[y] = 1;
            extra(v);
            v[z] = -1;
            extra(v);
        }
    } else {
        for (int i = 1; i <= 6; i++)
            add(corners[i]);
        // Signed distances from the three planes separating opposite vertices.
        Vector score = {f[1] + f[2] - 1, f[0] + f[2] - 1, f[0] + f[1] - 1};
        int skip = 0;
        for (int i = 1; i < 3; i++)
            if (std::abs(score[i]) < std::abs(score[skip]))
                skip = i;
        int x = (skip + 1) % 3, y = (skip + 2) % 3;
        bool a = score[x] > 0, b = score[y] > 0;
        I v = {1, 1, 1}, w = {0, 0, 0};
        if (a == b) {
            if (a)
                w[skip] = 2;
            else
                v[skip] = -1;
        } else {
            v[a ? x : y] = -1;
            w[a ? y : x] = 2;
        }
        add(v);
        add(w);
    }
    for (float &v : sum)
        v = .5f + (10.f / 103) * v;
    return sum;
}

// Equalize using the measured noise distribution and then invert the
// requested distribution. This step remains active with the ramp disabled.
float Mountain::remap(float v) const {
    auto lerp = [](float a, float b, float t) { return a + (b - a) * std::clamp(t, 0.f, 1.f); };
    int i = std::clamp(int(v * 50), 0, 49);
    auto a = distribution[i], b = distribution[i + 1];
    float q = lerp(a[1], b[1], (v - a[0]) / (b[0] - a[0]));
    auto it = std::upper_bound(desired.begin(), desired.end(), q,
                               [](float t, auto pair) { return t < pair[1]; });
    int j = std::clamp(int(it - desired.begin()) - 1, 0, 49);
    a = desired[j];
    b = desired[j + 1];
    return lerp(a[0], b[0], (q - a[1]) / (b[1] - a[1]));
}

float Mountain::scalar(Vector p) const { return sample(p)[0]; }

// World position and Terrain controls -> three normalized noise channels.
// Each channel accumulates its own octave weights before optional CDF remapping.
Mountain::Vector Mountain::noise(Vector xyz, const Terrain &s) const {
    for (float &v : xyz)
        v *= 1.f / s.element;
    constexpr float pivot = .315176f;
    Vector sum{}, weight{1, 1, 1}, energy{1, 1, 1};
    // The octaves control counts refinements *after* the initial sample.
    for (int level = 0; level <= s.octaves; level++) {
        auto v = sample(xyz);
        for (int k = 0; k < 3; k++) {
            float b = std::clamp((v[k] - .0434933f) / (.970121f - .0434933f), 0.f, 1.f);
            sum[k] += weight[k] * (b - pivot);
            if (level)
                energy[k] += 1.6f * weight[k] * weight[k];
            weight[k] *= 2 * b * s.roughness;
            xyz[k] *= s.lacunarity;
        }
    }
    for (int k = 0; k < 3; k++) {
        float d = sum[k] / std::sqrt(energy[k]);
        float t = 2 * (d + pivot) - 1;
        if (s.octaves)
            d *= 1 - .1f * t * t * std::min(1.f, s.roughness * 10);
        float u = std::clamp(d + pivot, 0.f, 1.f);
        sum[k] = s.raw ? u : remap(u);
    }
    return sum;
}
// Mountain (mountain1). Evaluate all channels at the original XYZ, then
// apply the signed displacement to X and Z. The returned Points preserve
// input ordering, Y and radius so pointwise comparisons stay meaningful.
Points Mountain::apply(Points pts, const Terrain &s) const {
    for (auto &p : pts) {
        auto v = noise({p.x, p.y, p.z}, s);
        p.x += s.amplitude * (2 * v[0] - 1);
        p.z += s.amplitude * (2 * v[2] - 1);
    }
    return pts;
}
} // namespace basic
