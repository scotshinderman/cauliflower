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
    static Grid draft() { return {400, 250, 360, .96}; }
};
struct Part {
    std::string name;
    double u, v, w, rx, ry, rz, x, y, z, sx, sy, sz, angle, fade;
    bool enabled = true;
    bool operator==(const Part &) const = default;
};
struct Recipe {
    std::vector<Part> parts;
    double mask = .5;
    bool motion = false;
    int frame = 0;
};
Recipe readAssembly(const std::string &path);
void validate(const Recipe &);
struct Volume {
    Grid grid;
    std::vector<float> density;
};

// Keeps OpenVDB types out of the UI and the Objective-C++ Metal backend.
class Assembly {
    struct Impl;
    std::shared_ptr<Impl> impl;

  public:
    explicit Assembly(const std::string &path);
    Volume build(const Recipe &, Grid, bool showMask = false);
    static constexpr size_t budget = 192ull << 20;
    void clearCache();
    size_t cachedBytes() const;
    size_t hits() const;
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
    int frame = -1;        // -1 omits the motion pass and extra headroom.
    float slice = -1;      // Normalized depth from back to front, -1 for shaded.
    float yaw = 0, pitch = 0, panX = 0, panY = 0, zoom = 1;
    bool draft = false;
    std::function<bool()> cancelled = {};
    unsigned samples = 0; // Progressive viewer path tracing, zero selects the fast march.
    float shoulder = -1; // Seed 999 HERO_CLOUD motion, normalized time.
    bool buds = false; // Grow new surface relief in shoulder material coordinates.
    std::string varianceDir; // Optional classic viewer diagnostics. Empty during normal draws.
    int transport =
        0; // 0 viewer, 1 single sun, 2 four sun terms, 3 sun + fill before atmosphere, 4 WDAS scene
};
struct SparseBinding;
class Renderer {
    struct Impl;
    std::unique_ptr<Impl> impl;
    Image walk(View, unsigned, std::function<void(unsigned, const Image &)>, bool ground, bool viewer,
               unsigned firstSample = 0);

  public:
    explicit Renderer(const std::string &shaderDirectory = {});
    ~Renderer();
    Renderer(Renderer &&) noexcept;
    Renderer &operator=(Renderer &&) noexcept;
    Renderer(const Renderer &) = delete;
    Renderer &operator=(const Renderer &) = delete;

    void upload(Volume volume);
    void bindSparse(const SparseBinding &);
    Image draw(View);
    Image trace(View, std::function<void(unsigned, const Image &)>, unsigned firstSample = 0);
    // Offline WDAS camera. RGB is radiance, alpha is the indirect sunlight
    // coefficient. The ground switch isolates the original preview setup.
    Image studioPath(unsigned samples, std::function<void(unsigned, const Image &)>,
                     bool ground = true, unsigned firstSample = 0,
                     std::function<bool()> cancelled = {});
    size_t allocatedBytes() const;
    void reset();
};
} // namespace cloud
