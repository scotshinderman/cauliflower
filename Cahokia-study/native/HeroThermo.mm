// Frame zero only. Use the real RF01 thermo dispatch on a new scalar state.
// The projection and transport kernels are never dispatched by this tool.
#include "Animate.hpp"
#include "Compute.hpp"
#include "HeroVolume.hpp"
#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <numeric>
#include <tbb/parallel_for.h>
#include <vector>

namespace {
using namespace std;
namespace fs = std::filesystem;
constexpr int N = 384, H = N * N, Z = 300, count = H * Z;
constexpr double dx = 4, reference = 290.58, waterScale = .001; // kg/m³ per positive fog unit
struct Level {
    float rho, upper, pi, p;
};
struct Pair {
    float x, y;
};
static_assert(sizeof(Pair) == 8 && sizeof(Level) == 16);

void save(const fs::path &path, const void *data, size_t bytes) {
    ofstream f(path, ios::binary);
    f.write(static_cast<const char *>(data), bytes);
    f.close();
    if (!f)
        throw runtime_error("Cannot write " + path.string());
}
// Same reference atmosphere as engine.hpp, sampled at 4 m centers and faces.
Level level(int k) {
    auto exner = [](double z) {
        return pow(1.0178, 287. / 1015) - 9.81 * z / (1015 * 289 * 1.00549);
    };
    auto rho = [&](double z) {
        return 1e5 * pow(exner(z), 1015. / 287 - 1) / (287 * 289 * 1.00549);
    };
    double z = (k + .5) * dx, pi = exner(z);
    return {float(rho(z)), float(rho(z + dx / 2)), float(pi), float(1e5 * pow(pi, 1015. / 287))};
}
// Align whole 3x3x3 source blocks with LES cells. Native Y is up. Reverse
// native Z to retain handedness. Zero-pad the last partial depth block.
constexpr int x0 = 48, y0 = 101, z0 = 45;
vector<float> restrictFog(const cloud::Volume &v) {
    if (v.grid.nx != 864 || v.grid.ny != 540 || v.grid.nz != 544)
        throw runtime_error("Unexpected HERO_CLOUD window");
    vector<float> a(count);
    tbb::parallel_for(0, 180, [&](int z) {
        for (int y = 0; y < 182; y++)
            for (int x = 0; x < 288; x++) {
                double s = 0;
                for (int dz = 0; dz < 3; dz++)
                    for (int dy = 0; dy < 3; dy++) {
                        int depth = 543 - (3 * y + dy);
                        if (depth < 0)
                            continue;
                        auto p = v.density.data() + (depth * 540 + 3 * z + dz) * 864 + 3 * x;
                        s += double(p[0]) + p[1] + p[2];
                    }
                a[(z + z0) * H + (y + y0) * N + x + x0] = float(s / 27);
            }
    });
    return a;
}
// Two separable odd-width box filters. Only the buoyancy prior and moisture
// halo are smoothed. Never feed the blurred volume to liquid reconstruction.
vector<float> smooth(vector<float> a, int radius) {
    vector<float> b(count);
    for (int pass = 0; pass < 2; pass++)
        for (int stride : {1, N, H}) {
            int length = stride == H ? Z : N;
            tbb::parallel_for(0, count / length, [&](int i) {
                int start = (i / stride) * length * stride + i % stride;
                double sum = 0;
                for (int j = -radius; j < length; j++) {
                    if (j + radius < length)
                        sum += a[start + (j + radius) * stride];
                    if (j > radius)
                        sum -= a[start + (j - radius - 1) * stride];
                    if (j >= 0)
                        b[start + j * stride] = float(max(0., sum / (2 * radius + 1)));
                }
            });
            a.swap(b);
        }
    return a;
}
// Invert RF01's saturation convention, including the (1-qt) factor.
// For prescribed ql and theta_v solve T, qt and theta_l together. The
// reference density converts kg/m³ to kg/kg. No hidden optical residual.
Pair invert(Level l, double fog, double core, double halo, double strength, double &target) {
    double ql = fog * waterScale / l.rho;
    double rh = ql > 0 ? 1. : .85 + .149 * min(1., halo / .05);
    target = strength * core / (core + .25);
    double tv = reference * (1 + target / 9.81);
    double t = l.pi * tv, qt = 0;
    for (int i = 0; i < 10; i++) {
        double e = 611.2 * exp(17.67 * (t - 273.15) / (t - 29.65));
        double ratio = rh * .622 * e / (l.p - e);
        qt = (ratio + ql) / (1 + ratio);
        t = l.pi * tv / (1 + .608 * qt - 1.608 * ql);
    }
    return {float((t - 2433.5 * ql) / l.pi - 289), float(qt * 1000 - 9)};
}
void convert(const char *path, const fs::path &dir, bool wedge, bool writeStates = false) {
    auto v = cloud::heroVolume(path);
    auto fog = restrictFog(v);
    double initial = accumulate(v.density.begin(), v.density.end(), 0.) / 27;
    if (!wedge)
        cloud::writeDetail(v, dir.string()); // Beside target.f32, for the tower96 command.
    v.density = {};
    auto halo = smooth(fog, 8);
    MTLCompileOptions *opts = [MTLCompileOptions new];
    opts.preprocessorMacros = @{@"RF_N" : @(N)};
    Compute gpu(@RF01_SOURCE, opts);
    auto pipeline = gpu.pipeline(@"thermo");
    auto buffer = [&](size_t bytes) {
        auto b = [gpu.device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        if (!b)
            throw runtime_error("Shared buffer allocation failed");
        return b;
    };
    auto a = buffer(count * sizeof(Pair)), levels = buffer(Z * sizeof(Level)),
         result = buffer(count * sizeof(Pair));
    auto state = (Pair *)a.contents;
    auto base = (Level *)levels.contents;
    auto fields = (Pair *)result.contents;
    // All variants share the same liquid target, clear-air humidity halo
    // and pressure profile. Only the thermal anomaly changes.
    ofstream table;
    if (wedge) {
        table.open(dir / "wedge.csv");
        table << "width_m,strength,peak,min,liquid_L1,leak_kg,plane_mean_max,b_error_max,clear_"
                 "positive_fraction\n";
    }
    for (int radius : {8, 2})
        for (int strength : {20, 10, 40}) {
            if (!wedge && (radius != 8 || strength != 20))
                continue;
            auto core = radius == 8 ? halo : smooth(fog, radius);
            tbb::parallel_for(0, Z, [&](int k) {
                auto l = base[k] = level(k);
                double target = 0;
                auto dry = invert(l, 0, 0, 0, 0, target);
                for (int i = k * H; i < (k + 1) * H; i++) {
                    if (fog[i] == 0 && halo[i] < 1e-10 && core[i] < 1e-10) {
                        state[i] = dry;
                        core[i] = 0;
                        continue;
                    }
                    state[i] = invert(l, fog[i], core[i], halo[i], strength * .001, target);
                    core[i] = target;
                }
            });
            auto cmd = [gpu.queue commandBuffer];
            auto enc = [cmd computeCommandEncoder];
            [enc setComputePipelineState:pipeline];
            [enc setBuffer:a offset:0 atIndex:0];
            [enc setBuffer:levels offset:0 atIndex:1];
            [enc setBuffer:result offset:0 atIndex:2];
            [enc dispatchThreadgroups:MTLSizeMake(Z, 1, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            [enc endEncoding];
            Compute::finish(cmd);
            double total = 0, back = 0, l1 = 0, mx = 0, maxMean = 0, maxB = 0, leak = 0;
            for (int k = 0; k < Z; k++) {
                double mean = accumulate(core.begin() + k * H, core.begin() + (k + 1) * H, 0.) / H;
                double sum = 0;
                for (int i = k * H; i < (k + 1) * H; i++) {
                    double b = fields[i].x, q = fields[i].y, qt = .009 + state[i].y * .001;
                    if (!isfinite(q) || !isfinite(qt) || !isfinite(b) || !isfinite(state[i].x) ||
                        q < 0 || q > qt)
                        throw runtime_error("Invalid moist state");
                    double r = q * base[k].rho / waterScale;
                    total += fog[i];
                    back += r;
                    l1 += abs(r - fog[i]);
                    mx = max(mx, abs(r - fog[i]));
                    if (!fog[i])
                        leak += r;
                    sum += b;
                    maxB = max(maxB, abs(b - (core[i] - mean)));
                }
                maxMean = max(maxMean, abs(sum / H));
            }
            cout.precision(10);
            cout << "restriction relative error " << abs(initial - total) / initial
                 << "\ntarget kg " << total * waterScale * 64 << "\nrecovered kg "
                 << back * waterScale * 64 << "\nrelative liquid L1 " << l1 / total
                 << "\npeak liquid error g/m3 " << mx << "\ndry leak kg " << leak * waterScale * 64
                 << "\nmax plane mean " << maxMean << "\nmax b error " << maxB << endl;
            if (!(total > 0 && abs(initial - total) < 1e-6 * initial && l1 < .001 * total &&
                  mx < .0001 && leak == 0 && maxMean < 1e-6 && maxB < 1e-5))
                throw runtime_error("Round trip failed");
            if (wedge) {
                int width = 4 * (2 * radius + 1);
                if(writeStates){
                    save(dir/("state-"+to_string(width)+"-"+to_string(strength)+".f32"),state,a.length);
                    save(dir/"levels.f32",base,levels.length);
                }
                vector<float> slice(N * Z);
                double peak = 0, low = 0, positive = 0, clear = 0;
                for (int i = 0; i < count; i++) {
                    double b = fields[i].x;
                    peak = max(peak, b);
                    low = min(low, b);
                    positive += max(0., b);
                    if (!fog[i])
                        clear += max(0., b);
                    if (i / N % N == 173)
                        slice[(i / H) * N + i % N] = b;
                }
                table << width << ',' << strength * .001 << ',' << peak << ',' << low << ','
                      << l1 / total << ',' << leak * waterScale * 64 << ',' << maxMean << ','
                      << maxB << ',' << clear / positive << endl;
                if (!table)
                    throw runtime_error("Cannot write wedge metrics");
                save(dir / ("b-" + to_string(width) + "-" + to_string(strength) + ".f32"),
                     slice.data(), slice.size() * 4);
                continue;
            }
            save(dir / "state.f32", state, a.length);
            save(dir / "levels.f32", base, levels.length);
            save(dir / "thermo.f32", fields, result.length);
            save(dir / "target.f32", fog.data(), count * 4);
        }
}

void load(const fs::path &path, void *data, size_t bytes) {
    if (fs::file_size(path) != bytes || !ifstream(path, ios::binary).read((char *)data, bytes))
        throw runtime_error("Invalid field: " + path.string());
}
// The reconstructed branch deliberately has no access to the original
// particles or VDB. Only rho and the solver output ql feed the renderer.
cloud::Volume restore(const fs::path &dir, bool target) {
    vector<float> r(count);
    if (target)
        load(dir / "target.f32", r.data(), count * 4);
    else {
        Level l[Z];
        load(dir / "levels.f32", l, sizeof(l));
        vector<Pair> b(count);
        load(dir / "thermo.f32", b.data(), count * sizeof(Pair));
        for (int i = 0; i < count; i++)
            r[i] = b[i].y * l[i / H].rho / waterScale;
    }
    cloud::Grid g{864, 540, 544, .48};
    cloud::Volume v{g, vector<float>(g.count())};
    tbb::parallel_for(0, g.nz, [&](int depth) {
        float y = y0 + (543 - depth - 1) / 3.f;
        int j = int(y);
        for (int h = 0; h < g.ny; h++) {
            float z = z0 + (h - 1) / 3.f;
            int k = int(z);
            for (int u = 0; u < g.nx; u++) {
                float x = x0 + (u - 1) / 3.f;
                int i = int(x);
                auto sample = [&](int offset) { return lerp(r[offset], r[offset + 1], x - i); };
                auto plane = [&](int k1) {
                    int offset = k1 * H + j * N + i;
                    return lerp(sample(offset), sample(offset + N), y - j);
                };
                v.density[(depth * g.ny + h) * g.nx + u] = lerp(plane(k), plane(k + 1), z - k);
            }
        }
    });
    return v;
}
void render(const fs::path &dir, const string &which) {
    if (which != "target" && which != "reconstructed")
        throw runtime_error("Unknown render branch");
    cloud::Renderer gpu;
    auto v = restore(dir, which == "target");
    // Identical to the disney-transport --hero command, including the sample sequence.
    v.grid.spacing = .416666667 * (1225. / 736.) * 4 / 1.62 * 800 / v.grid.nx;
    gpu.upload(std::move(v));
    gpu.studioPath(1024,
                   [](unsigned n, const cloud::Image &) {
                       if (n % 128 == 0)
                           cout << n << " spp" << endl;
                   })
        .write((dir / which).string());
}
} // namespace
int commandHeroThermo(int argc, char **argv) {
    @autoreleasepool {
        try {
            if (argc == 4 && std::string(argv[1]) == "--render") {
                render(argv[2], argv[3]);
                return 0;
            }
            if (argc == 4 && (std::string(argv[1]) == "--wedge" || std::string(argv[1])=="--states")) {
                fs::create_directories(argv[3]);
                convert(argv[2], argv[3], true, std::string(argv[1])=="--states");
                return 0;
            }
            if (argc != 3)
                throw std::runtime_error("Cahokia hero-thermo HERO_CLOUD.vdb OUTPUT_DIR");
            fs::create_directories(argv[2]);
            convert(argv[1], argv[2], false);
        } catch (const std::exception &e) {
            std::cerr << e.what() << "\n";
            return 1;
        }
    }
    return 0;
}
