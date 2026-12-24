#include "Commands.hpp"
#include "integrate.hpp"
#include "profiles.hpp"
#include <chrono>
#include <cmath>
#include <cstdio>
#include <filesystem>
#include <stdexcept>
#include <string>
#include <vector>

// kg of liquid per m³ of air. x fastest, then y, then height. The full
// float32 field is saved after the same saturation solve used for the map.
static void capture(const char *folder, const Sim &s, const Snapshot &f) {
    namespace fs = std::filesystem;
    fs::create_directories(folder);
    auto path = fs::path(folder) / (std::to_string(int(f.t)) + ".lwc");
    auto tmp = path.string() + ".partial";
    FILE *stream = fopen(tmp.c_str(), "wb");
    if (!stream)
        throw std::runtime_error("cannot open volume");
    auto l = (const Level *)s.levels.contents;
    auto b = (const float *)s.b.contents;
    const int H = s.H;
    std::vector<float> plane(H), column(H, 0);
    for (int k = 0; k < Z; k++) {
        for (int j = 0; j < H; j++) {
            plane[j] = l[k].rho * b[2 * (j + H * k) + 1];
            column[j] += plane[j] * 5;
        }
        if (fwrite(plane.data(), sizeof(float), H, stream) != H)
            throw std::runtime_error("short volume write");
    }
    if (fclose(stream))
        throw std::runtime_error("volume flush");
    for (int j = 0; j < H; j++)
        if (!std::isfinite(column[j]) || fabs(column[j] * 1000 - f.path[j]) > .002)
            throw std::runtime_error("volume vs map mismatch");
    fs::rename(tmp, path);
}

// Always checks the solver first. Without an output file it stops there.
int commandSolve(int argc, char **argv) {
    Arguments args(argc, argv, {"cells", "inversion", "profiles", "volumes"});
    if (args.words.size() != 0 && args.words.size() != 2)
        throw std::runtime_error("RF01 solve [SECONDS OUTPUT.bin] [cells=192] [inversion=1] [profiles=CSV] [volumes=DIR]");
    Sim s(Physics::rf01(args.number("cells", 96)));
    s.inversion = args.number("inversion", 0);
    s.test();
    s.verify();
    if (args.words.empty())
        return 0;
    const std::string table = args.text("profiles"), folder = args.text("volumes");
    FILE *file = fopen(args.words[1].c_str(), "wb");
    FILE *prof = table.empty() ? nullptr : fopen(table.c_str(), "w");
    if (!file || (!table.empty() && !prof))
        throw std::runtime_error("Cannot open the output files");
    auto start = std::chrono::steady_clock::now();
    integrate(s, std::stoi(args.words[0]), [&](const Snapshot &f) {
        auto bytes = f.bytes();
        if (fwrite(bytes.data(), bytes.size(), 1, file) != 1)
            throw std::runtime_error("write failed");
        fflush(file);
        if (prof)
            profiles(prof, s, f);
        if (!folder.empty() && (int(f.t) % 300 == 0 || (f.t >= 2400 && f.t <= 5400)))
            capture(folder.c_str(), s, f);
        printf("%.0f %.3f %.4f %.4f %.3g %.2f\n", f.t, f.mean, f.sd, f.peak, s.div,
               std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count());
        fflush(stdout);
        return true;
    });
    if (prof)
        fclose(prof);
    fclose(file);
    return 0;
}
