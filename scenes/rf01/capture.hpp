#pragma once
#include "sim.hpp"
#include "snapshot.hpp"
#include <filesystem>
// kg of liquid per m³ of air. x fastest, then y, then height. The full
// float32 field is saved after the same saturation solve used for the map.
inline void capture(const char *folder, const Sim &s, const Snapshot &f) {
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
