#pragma once
// Geometry shared by the standalone sampler and the diagnostic replay worker.
#include <cstddef>
#include <filesystem>
#include <vector>

namespace shape {
struct V {
    float x = 0, y = 0, z = 0;
    V operator+(V a) const;
    V operator-(V a) const;
    V operator*(float f) const;
    float length() const;
    V unit() const;
};
// Internal growth state. The normal orients child scatter and fresh marks
// eligible parents. Only position and radius cross the .points boundary.
struct Particle {
    V p;
    float r = 0;
    V n = {0, 0, 1};
    bool fresh = true;
};
using Cloud = std::vector<Particle>;
struct Stream {
    size_t rank;
    float gate;
    V u[5];
};

struct Settings {
    int seed = 1, offset = 30, passes = 3;
    float length = 2, width = .25f, distortion = 1, lift = 1, minimum = 1, maximum = 2;
};
// Supplies the noise and random numbers.
struct Sampler {
    virtual ~Sampler() = default;
    // Moves the guide points.
    virtual void distort(Cloud &lines) = 0;
    // Assign radii to the guides and to the children of growth pass k.
    virtual void primary(Cloud &guides) = 0;
    virtual void secondary(int k, Cloud &children) = 0;
    // One scatter stream per particle, in shuffled order.
    virtual std::vector<Stream> samples(int k, size_t count) = 0;
    // Whether the index-th eligible parent grows children.
    virtual bool emit(const Stream &stream, size_t index) = 0;
};

// Cloud Shape Generate (cloudshapegenerate1). Settings and a sampler define
// the guides, radii and scatter streams. Each stage is saved in the directory as
// NAME.points. passN is unscaled feedback state, shapeN is the reduced
// XYZR point set with its base clamped to Y=0 and lengths multiplied by ten.
void generate(const Settings &cfg, Sampler &sampler, const std::filesystem::path &directory);
} // namespace shape
