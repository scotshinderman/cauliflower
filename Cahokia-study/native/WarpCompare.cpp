#include "Warp.hpp"
#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
namespace fs = std::filesystem;
using namespace billowy;

// Scalar RMS for noise, component RMS for 4D positions and gradients.
struct Error {
    double square = 0, peak = 0;
    size_t count = 0;
    void add(float x) {
        if (!std::isfinite(x))
            throw std::runtime_error("Nonfinite field");
        square += double(x) * x;
        peak = std::max(peak, std::abs(double(x)));
        count++;
    }
    void add(V x) {
        for (int k = 0; k < 4; k++)
            add(x[k]);
    }
    double rms() const { return std::sqrt(square / count); }
};
struct Stats {
    Error original, originalAvg, wOnly, position, gradient, warp, raw, average, local, localGrad;
    std::vector<float> diff;
    void print(int layer, int step) {
        std::sort(diff.begin(), diff.end());
        auto q = [&](double f) { return diff[size_t(f * (diff.size() - 1))]; };
        std::cout << layer << ',' << step << ',' << diff.size();
        for (auto e : {original, originalAvg, wOnly, position, raw, gradient, warp, average, local,
                       localGrad})
            std::cout << ',' << e.rms();
        std::cout << ',' << q(.5) << ',' << q(.95) << ',' << q(.99) << ',' << average.peak << '\n';
    }
};
std::vector<float> read(const fs::path &path, size_t count) {
    std::vector<float> data(count);
    std::ifstream f(path, std::ios::binary);
    if (!f.read(reinterpret_cast<char *>(data.data()), count * 4) || f.peek() != EOF)
        throw std::runtime_error("Bad input " + path.string());
    return data;
}
int commandWarp(int argc, char **argv) {
    try {
        if (argc != 3)
            throw std::runtime_error("Cahokia warp basis.bin capture_dir");
        XNoise4 basis(argv[1]);
        fs::path dir = argv[2], sites = dir.parent_path() / "first-pass/surfaceP.bin";
        size_t n = fs::file_size(sites) / 12;
        if (!n)
            throw std::runtime_error("No points");
        auto points = read(sites, n * 3);
        std::cout
            << std::setprecision(9)
            << "layer,octave,count,old_raw,old_avg,w_only_avg,position,raw,gradient,warp,avg,"
               "replay_raw,replay_gradient,avg_abs_median,avg_abs_p95,avg_abs_p99,avg_abs_max\n";
        bool pass = true;
        for (int layer : {0, 10}) {
            std::vector<float> h[8];
            Stats stats[8];
            for (int j = 0; j < 8; j++)
                h[j] = read(dir / (std::to_string(layer) + "-" + std::to_string(j + 1) + ".bin"),
                            14 * n);
            for (size_t i = 0; i < n; i++) {
                V p = {points[3 * i], points[3 * i + 1], points[3 * i + 2], 0};
                auto run = [&](WarpStep *steps, Schedule mode) {
                    fractal(basis, p, layer, 1.82801f, 0, .65f, steps, mode);
                };
                WarpStep original[warpOctaves], fixed[warpOctaves], matched[warpOctaves];
                run(original, Schedule::Original);
                run(fixed, Schedule::FixWOnly);
                run(matched, Schedule::Matched);
                for (int j = 0; j < warpOctaves; j++) {
                    auto &m = stats[j];
                    auto &s = matched[j];
                    auto vec = [&](size_t start) {
                        auto x = h[j].data() + start * n + i * 4;
                        return V{x[0], x[1], x[2], x[3]};
                    };
                    V pos = vec(0), grad = vec(4);
                    float raw = h[j][12 * n + i], avg = h[j][13 * n + i];
                    auto replay = basis(pos);
                    m.original.add(original[j].raw - raw);
                    m.originalAvg.add(original[j].average - avg);
                    m.wOnly.add(fixed[j].average - avg);
                    m.position.add(s.position - pos);
                    m.raw.add(s.raw - raw);
                    m.gradient.add(s.gradient - grad);
                    m.warp.add(s.warp - vec(8));
                    m.average.add(s.average - avg);
                    m.local.add(replay.value - raw);
                    m.localGrad.add(replay.gradient - grad);
                    m.diff.push_back(std::abs(s.average - avg));
                }
            }
            for (int j = 0; j < 8; j++) {
                stats[j].print(layer, j + 1);
                pass &= stats[j].average.rms() < 1e-5 && stats[j].local.rms() < 1e-6;
            }
        }
        return pass ? 0 : 1;
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
}
