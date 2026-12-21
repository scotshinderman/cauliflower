// Generate native noise coefficients for the existing readers. No HIP,
// reference basis, fitted cloud samples or Houdini SDK required.
#include "Mountain.hpp"
#include <algorithm>
#include <charconv>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <numeric>
#include <random>

namespace fs = std::filesystem;
constexpr int N = 8192;
struct Random {
    std::mt19937 engine;
    float unit() { return (engine() >> 8) * 0x1p-24f; }
    // Specify the shuffle rather than relying on a library's distribution.
    template <class T> void permutation(std::ostream &out) {
        std::array<T, N> a;
        std::iota(a.begin(), a.end(), T{0});
        for (uint32_t n = N; n > 1; --n) {
            uint32_t v;
            do
                v = engine();
            while (v < (-n) % n);
            std::swap(a[n - 1], a[v % n]);
        }
        out.write(reinterpret_cast<const char *>(a.data()), sizeof a);
    }
};
static std::ofstream output(fs::path path) {
    std::ofstream out;
    out.exceptions(std::ios::badbit | std::ios::failbit);
    out.open(path, std::ios::binary);
    return out;
}
static void curve(fs::path path, const std::vector<float> &samples = {}) {
    auto out = output(path);
    out << std::setprecision(9);
    for (int i = 0; i <= 50; i++) {
        float x = i / 50.f, y = x;
        if (!samples.empty() && i > 0 && i < 50)
            y = float(std::upper_bound(samples.begin(), samples.end(), x) - samples.begin()) /
                samples.size();
        out << x << " " << y << "\n";
    }
    out.close();
}
int commandSeedNoise(int argc, char **argv) {
    try {
        if (argc != 3)
            throw std::runtime_error("Cahokia seed-noise UINT32 NEW_DIRECTORY");
        uint32_t seed;
        std::string arg = argv[1];
        auto end = arg.data() + arg.size();
        auto parse = std::from_chars(arg.data(), end, seed);
        if (parse.ec != std::errc{} || parse.ptr != end)
            throw std::runtime_error("Invalid seed");
        fs::path root = argv[2], mount = root / "Mountain/reference", flow = root / "Billowy/flow";
        if (!fs::create_directories(root))
            throw std::runtime_error("Choose a new directory");
        fs::create_directories(mount);
        fs::create_directories(flow);
        Random x{std::mt19937(seed)}, f{std::mt19937(seed ^ 0x3fa8123du)};
        auto basis = output(mount / "basis.bin");
        for (int i = 0; i < 4; i++)
            x.permutation<int32_t>(basis);
        for (int i = 0; i < 3 * (N + 8); i++) {
            float g = x.unit() - .5f;
            basis.write(reinterpret_cast<const char *>(&g), sizeof g);
        }
        basis.close();
        auto wind = output(flow / "basis.bin");
        wind.write("FLOW3D01", 8);
        for (int i = 0; i < 3; i++)
            f.permutation<uint16_t>(wind);
        // Each corner stores the XYZ derivative vectors of a three-channel
        // field. Adjacent hashes share two vectors via a sliding window.
        std::array<std::array<float, 3>, N + 2> g;
        for (auto &row : g)
            for (float &v : row)
                v = (f.unit() - .5f) * 1.1f;
        for (int i = 0; i < N; i++)
            wind.write(reinterpret_cast<const char *>(&g[i]), 9 * sizeof(float));
        wind.close();
        // Mountain's raw mode bypasses both remap curves. Estimate the CDF
        // from this seed's own default terrain, targeting uniform output.
        curve(mount / "DESIRED_CDF.txt");
        curve(mount / "NOISE_TYPE_CDF.txt");
        basic::Mountain terrain(mount.string());
        basic::Terrain cfg;
        cfg.raw = true;
        std::vector<float> samples;
        for (int i = 0; i < 131072; i++) {
            auto coord = [&] { return (x.unit() - .5f) * 1024; };
            auto v = terrain.noise({coord(), coord(), coord()}, cfg);
            samples.insert(samples.end(), v.begin(), v.end());
        }
        std::sort(samples.begin(), samples.end());
        curve(mount / "NOISE_TYPE_CDF.txt", samples);
        auto metadata = output(root / "seed.txt");
        metadata << seed << "\n";
        metadata.close();
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
    return 0;
}
