#include "LobeState.hpp"
#include "Tall.hpp"
using namespace lobes;
constexpr unsigned Z = 640, cells = N * N * Z;
// Sparse output only. The live solver never drops empty cells or changes precision.
void save(fs::path dir, int s, Shoulder &sim, unsigned steps, float div, double start,
          std::ofstream &log) {
    auto file = dir / (std::to_string(s) + ".runs");
    std::ofstream out(file.string() + ".tmp", std::ios::binary);
    auto f = sim.moist ? data(sim.liquid) : data(sim.cloud);
    auto tracer = data(sim.cloud), water = sim.moist ? data(sim.water) : nullptr;
    float scale = sim.moist ? 1000.f : 1.f;
    float peak = 0;
    double mass = 0, total = 0, visible = 0;
    unsigned top = 0, bottom = Z, edge = N;
    std::vector<__fp16> row;
    row.reserve(256);
    for (unsigned i = 0; i < cells; i += 256) {
        unsigned a = 256, b = 0;
        row.clear();
        for (unsigned j = i; j < i + 256; j++) {
            float v = f[j] * scale;
            total += water ? water[j] : 0;
            mass += tracer[j];
            visible += v;
            peak = std::max(peak, v);
            row.push_back(v);
            if (std::abs(v) > 1.e-6f) {
                a = std::min(a, j - i);
                b = j - i + 1;
            }
            if (v >= .1f) {
                unsigned x = j % 256, y = j / 256 % 256;
                top = std::max(top, j / 65536 + 1);
                bottom = std::min(bottom, j / 65536);
                edge = std::min({edge, x, 255 - x, y, 255 - y});
            }
        }
        if (b > a) {
            unsigned pair[] = {i + a, b - a};
            out.write((const char *)pair, 8);
            out.write((const char *)(row.data() + a), 2 * (b - a));
        }
    }
    out.close();
    if (!out || !std::isfinite(total + mass + visible))
        throw std::runtime_error("bad output");
    fs::rename(file.string() + ".tmp", file);
    log << s << ',' << steps << ',' << div << ',' << mass << ',' << total << ',' << visible << ',' << peak
        << ',' << 2 * top << ',' << 2 * bottom << ',' << 2 * edge << ','
        << NSDate.timeIntervalSinceReferenceDate - start << std::endl;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        try {
            if (argc != 4)
                throw std::runtime_error("usage: tall_trial B|C root seconds");
            std::string mode(argv[1]);
            bool moist = mode == "C";
            int end = std::stoi(argv[3]);
            if ((!moist && mode != "B") || end < 0 || end > 180)
                throw std::runtime_error("invalid parameters");
            auto dir = fs::path(argv[2]) / mode;
            fs::create_directories(dir);
            Shoulder sim(dir, 0, moist, true, N, false, false, 0, N * spacing, false, Z);
            sim.grid.size.w = 3;
            for (auto face : sim.faces)
                memset(face.contents, 0, face.length);
            initialize(data(sim.cloud), &sim);
            for (auto item :
                 {std::make_pair("initial", sim.cloud), std::make_pair("buoyancy", sim.buoyancy)}) {
                std::ofstream raw(dir / item.first, std::ios::binary);
                raw.write((const char *)item.second.contents, 4 * N * N * N);
            }
            Tall pressure(Z);
            unsigned steps = 0;
            std::ofstream log(dir / "stats.csv");
            log << "s,steps,div,tracer,water,visible,peak,top,bottom,side,wall\n"
                << std::setprecision(12);
            double start = NSDate.timeIntervalSinceReferenceDate;
            for (int s = 0; s <= end; s++) {
                @autoreleasepool {
                    float div = 0;
                    while (s - sim.time > 1.e-5f) {
                        @autoreleasepool {
                            float dt = std::min(s - sim.time, 1.f / (pressure.speed + .5f));
                            auto residual =
                                sim.advanceWith(dt, [&] { return pressure.project(sim.next); });
                            div = std::max(div, residual);
                            ++steps;
                        }
                    }
                    save(dir, s, sim, steps, div, start, log);
                }
            }
            return 0;
        } catch (const std::exception &e) {
            std::cerr << e.what() << std::endl;
            return 1;
        }
    }
}
