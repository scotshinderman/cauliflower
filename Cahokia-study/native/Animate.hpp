#pragma once
#include "Cloud.hpp"
#include <functional>
#include <optional>
#include <string>

namespace cloud {
struct SparseBinding;

// The finished cloud as the simulator's starting files, in an existing folder.
// detail.f16 holds the positive density as float16, 864 x 544 x 540 voxels of
// 4/3 m with X fastest and height slowest. target.f32 averages it over 4 m cells.
void writeDetail(const Volume &, const std::string &folder);
void writeForm(const Volume &, const std::string &folder);
void writeForm(const SparseBinding &, const std::string &folder);

struct Animation {
    View view; // Camera, sun and samples per pixel. Zero samples marches instead.
    float exposure, filmic;
    int seconds; // Simulated. Each second is one frame.
    static constexpr int rate = 15, longest = 60;
};
// The "movie" section of a run's settings.json holds the last finished movie's
// camera, sun, display and length, so the command line can repeat it. Saving
// needs an existing file. Loading returns nothing if there is no such section.
// Both throw if the file is damaged.
void saveShot(const Animation &, const std::string &settings);
std::optional<Animation> loadShot(const std::string &settings);
// Compares everything saveShot stores.
bool sameShot(const Animation &, const Animation &);

// Evolve a written form and encode it with the viewer's renderer. The simulator
// runs as a separate process. Returns false if cancelled. Throws on failure.
bool animate(const std::string &form, const std::string &movie, const Animation &,
             const std::function<void(int done, int total)> &progress,
             const std::function<bool()> &cancelled);
} // namespace cloud
