#include "Shoulder.hpp"
#include "Surface.hpp"
#include <iostream>
#include <Accelerate/Accelerate.h>
namespace fs = std::filesystem;
constexpr unsigned N = 256, cells = N * N * N;
constexpr float spacing = 2, radius = 100, center = 192, RH = .90f;
using Buf = id<MTLBuffer>;
float *data(Buf b) { return static_cast<float *>(b.contents); }
surface::Options geometry(unsigned g) { return {g, .5f, 1.3f, .76f, .13f, .72f, .19f, .78f, 8}; }

// The construction uses Y up. The MAC grid is Z up and the camera faces
// positive Y. Sample the same ordered union and half-voxel density ramp.
void initialize(float *field, Shoulder *solver, int second = 0) {
    surface::Tree tree(geometry(solver ? 2 : 4));
    if (!solver)
        tree.pose(second / 60.f, 2);
    constexpr float ramp = .65f * spacing / radius;
    for (unsigned z = 0; z < N; ++z)
        for (unsigned y = 0; y < N; ++y)
            for (unsigned x = 0; x < N; ++x) {
                unsigned i = x + N * (y + N * z);
                surface::V q = {(x + .5f) * spacing - 256, (z + .5f) * spacing - center,
                                256 - (y + .5f) * spacing};
                q /= radius;
                float f = std::clamp(.5f + .5f * tree.depth(q, tree.balls.size()) / ramp, 0.f, 1.f);
                f = f * f * (3 - 2 * f);
                field[i] = f;
                if (!solver)
                    continue;
                // A shared warm core with smoothly overlapping lobe anomalies.
                // Temperature supplements reach their maxima at child centers.
                float anomaly = .65f;
                if (f > 0)
                    for (unsigned j = 1; j < tree.balls.size(); ++j) {
                        auto b = tree.balls[j];
                        auto d = (q - b.xyz) / b.w;
                        float strength = .55f + .8f * float((j * 2654435761u) >> 16) / 65536.f;
                        anomaly = std::max(anomaly, .65f + strength * std::exp(-simd_dot(d, d)));
                    }
                float temp = f * anomaly;
                float sat = .016f * std::exp(-(z + .5f) * spacing / 1500.f);
                float vapor = f > 0 ? sat * std::exp(.06f * temp) : RH * sat;
                float liquid = Shoulder::liquidScale * f;
                data(solver->buoyancy)[i] = 9.81f * (temp / 300.f + .61f * (vapor - RH * sat) - liquid);
                if (solver->moist) {
                    data(solver->theta)[i] = temp - 2490.f * liquid;
                    data(solver->water)[i] = vapor + liquid;
                    data(solver->liquid)[i] = liquid;
                }
            }
}
void save(fs::path dir, int second, const float *values) {
    auto name = dir / (std::to_string(second) + ".f32");
    std::ofstream out(name.string() + ".part", std::ios::binary);
    out.write((const char *)values, cells * sizeof(float));
    out.close();
    if (!out)
        throw std::runtime_error("snapshot write failed");
    fs::rename(name.string() + ".part", name);
}
int main(int argc, char **argv) {
    @autoreleasepool {
        try {
            if (argc != 4)
                throw std::runtime_error("usage: lobe_trial A|B|C ROOT seconds");
            std::string mode = argv[1];
            fs::path dir = fs::path(argv[2]) / mode;
            int seconds = std::stoi(argv[3]);
            if (seconds < 0 || seconds > 60 || (mode != "A" && mode != "B" && mode != "C"))
                throw std::runtime_error("invalid arguments");
            fs::create_directories(dir);
            std::vector<float> image(cells);
            if (mode == "A") {
                for (int s = 0; s <= seconds; ++s) {
                    initialize(image.data(), nullptr, s);
                    save(dir, s, image.data());
                }
                return 0;
            }
            bool moist = mode == "C";
            Shoulder sim(dir, 0, moist, true, N, false, false, 0, N * spacing, false);
            sim.grid.size.w = 3;
            for (auto face : sim.faces)
                memset(face.contents, 0, face.length);
            initialize(data(sim.cloud), &sim);
            save(dir, -1, data(sim.buoyancy));
            unsigned steps = 0;
            std::ofstream log(dir / "stats.csv");
            log << "second,steps,peak_divergence,peak_residual,up,down,tracer,visible,min,max,water,"
                   "condensed,evaporated,wall\n"
                << std::setprecision(12);
            double start = NSDate.timeIntervalSinceReferenceDate;
            for (int s = 0; s <= seconds; ++s) {
                @autoreleasepool {
                    double div = 0, res = 0;
                    while (s - sim.time > 1.e-5f) {
                        @autoreleasepool {
                            float speed = 0;
                            for (auto face : sim.faces) {
                                float peak;
                                vDSP_maxmgv(data(face), 1, &peak, face.length / 4);
                                speed += peak;
                            }
                            float dt = std::min(s - sim.time, .5f * spacing / (speed + .5f));
                            auto stats = sim.step(dt);
                            div = std::max(div, stats.peakDivergence);
                            res = std::max(res, stats.relativeResidual);
                            ++steps;
                        }
                    }
                    double mass = 0, total = 0, water = 0;
                    float high = 0, low = 0, minQ = 1, maxQ = 0;
                    auto w = data(sim.faces[2]), tracer = data(sim.cloud);
                    float *ql = moist ? data(sim.liquid) : nullptr,
                          *qt = moist ? data(sim.water) : nullptr;
                    for (unsigned i = 0; i < cells; i++) {
                        high = std::max(high, w[i]);
                        low = std::min(low, w[i]);
                        mass += tracer[i];
                        if (moist)
                            water += qt[i];
                        float value = moist ? ql[i] / Shoulder::liquidScale : tracer[i];
                        total += value;
                        minQ = std::min(minQ, value);
                        maxQ = std::max(maxQ, value);
                        image[i] = value;
                    }
                    if (!std::isfinite(total + water + mass) || div > 1.01e-5 || res > 1.01e-5)
                        throw std::runtime_error("bad state");
                    save(dir, s, s == 0 ? tracer : image.data());
                    if (moist && s % 5 == 0)
                        save(dir, 100 + s, tracer);
                    log << s << ',' << steps << ',' << div << ',' << res << ',' << high << ',' << low
                        << ',' << mass << ',' << total << ',' << minQ << ',' << maxQ << ',' << water
                        << ',' << sim.condensed << ',' << sim.evaporated << ','
                        << NSDate.timeIntervalSinceReferenceDate - start << std::endl;
                }
            }
            return 0;
        } catch (const std::exception &e) {
            std::cerr << e.what() << std::endl;
            return 1;
        }
    }
}
