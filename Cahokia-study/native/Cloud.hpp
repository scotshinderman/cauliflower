#pragma once
#include <array>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace cloud {
// World axes are image right, up and toward the camera. Samples lie at
// corner + (index + 0.5) * spacing. X is contiguous in CPU memory.
struct Grid {
    int nx = 800, ny = 500, nz = 719;
    double spacing = .48;
    std::array<float, 3> corner{-192, -120, -173};
    size_t count() const { return size_t(nx) * ny * nz; }
    bool operator==(const Grid &) const = default;
};
struct Volume {
    Grid grid;
    std::vector<float> density;
};

struct Image {
    unsigned width, height;
    // RGBA in scene-linear light, unexposed. Alpha stores opacity.
    std::vector<std::array<float, 4>> pixels;
    std::vector<unsigned char> rgb(float stops = 0, float filmic = 0) const;
    // Live display curve. rgb() retains the original offline shot response.
    std::vector<unsigned char> displayRgb(float stops, float filmic) const;
    void write(const std::string &path) const;
};
struct View {
    unsigned width = 1024; // Orthographic image, 8:5 at rest.
    float slice = -1;      // Normalized depth from back to front, -1 for shaded.
    float yaw = 0, pitch = 0, panX = 0, panY = 0, zoom = 1;
    bool draft = false;
    std::function<bool()> cancelled = {};
    unsigned samples = 0; // Progressive viewer path tracing, zero selects the fast march.
    float shoulder = -1; // Seed 999 HERO_CLOUD motion, normalized time.
    bool buds = false; // Grow new surface relief in shoulder material coordinates.
    std::string varianceDir; // Optional classic viewer diagnostics. Empty during normal draws.
    int transport = 0; // 0 viewer, 4 studio scene, 5 sky and fill without direct sun.
    std::array<float, 3> sunDirection{-0.49f, 0.86f, -0.04f};
    std::array<float, 3> sunColor{1, 1, 1};
};
struct SparseBinding;
class Renderer {
    struct Impl;
    std::shared_ptr<Impl> impl;
    Image walk(View, unsigned, std::function<void(unsigned, const Image &)>,
               bool viewer, unsigned firstSample = 0);

  public:
    Renderer();
    void upload(Volume volume);
    void bindSparse(const SparseBinding &);
    Image draw(View);
    Image trace(View, std::function<void(unsigned, const Image &)>, unsigned firstSample = 0);
    // Offline studio camera with a ground disk. RGB is radiance, alpha is the
    // indirect sunlight coefficient.
    Image studioPath(unsigned, std::function<void(unsigned, const Image &)>,
                     unsigned firstSample = 0,
                     std::function<bool()> cancelled = {});
    size_t allocatedBytes() const;
    void reset();
};
} // namespace cloud
