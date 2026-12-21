#include "HeroVolume.hpp"
#include "Fog.hpp"
#include "LightingSettings.h"
#include <filesystem>
#include <sstream>
#include <tbb/parallel_for.h>

namespace cloud {
// Graph preview boundary. Read scalar density or a surface SDF and return
// a dense X-fastest float volume for Metal. All stages use the same crop,
// so selecting a small branch cannot recenter or magnify it. Optional grid
// attributes describe the source before cropping and display conversion.
Volume heroVolume(const std::string &path, GridInfo *info) {
    openvdb::initialize();
    openvdb::io::File file(path);
    file.open();
    bool surface = !file.hasGrid("density") && file.hasGrid("surface");
    auto src =
        openvdb::gridPtrCast<openvdb::FloatGrid>(file.readGrid(surface ? "surface" : "density"));
    file.close();
    if (!src || src->empty() || !src->hasUniformVoxels() ||
        std::abs(src->voxelSize()[0] - .05) > 1.e-6)
        throw std::runtime_error("Expected a nonempty Basic Billowy grid at 0.05 spacing");
    // Convert VDB resets the index origin in HERO_CLOUD. Preserve its world
    // placement and discard the empty halo created by VDB Activate.
    auto shift = src->worldToIndex(openvdb::Vec3d(0));
    auto zero = openvdb::Coord::round(shift);
    if ((zero.asVec3d() - shift).length() > .002)
        throw std::runtime_error("Expected grid-aligned Basic Billowy origin");
    using namespace lighting;
    Grid g{cropX, cropY, cropZ, spacing};
    Volume v{g, std::vector<float>(g.count())};
    auto box = src->evalActiveVoxelBoundingBox();
    if (info) {
        auto add = [&](const char *name, auto value) {
            std::ostringstream out;
            out << value;
            info->emplace_back(name, out.str());
        };
        add("File", std::filesystem::path(path).filename().string());
        add("Grid", src->getName());
        add("Type", src->valueType());
        add("Class", src->gridClassToString(src->getGridClass()));
        add("Voxel size", src->voxelSize()[0]);
        add("Active voxels", src->activeVoxelCount());
        add("Dimensions", box.dim());
        add("Minimum index", box.min());
        add("Maximum index", box.max());
        add("Background", src->background());
    }
    auto base = zero + openvdb::Coord(startX, startY, startZ);
    box.intersect(openvdb::CoordBBox(base, base + openvdb::Coord(g.nx - 1, g.ny - 1, g.nz - 1)));
    if (box.empty())
        throw std::runtime_error("No HERO_CLOUD density in frame");
    tbb::parallel_for(box.min().x(), box.max().x() + 1, [&](int x) {
        auto acc = src->getConstAccessor();
        for (int y = box.min().y(); y <= box.max().y(); y++)
            for (int z = box.min().z(); z <= box.max().z(); z++) {
                // Signed fog survives in the VDB. Only positive extinction
                // participates in the shared Metal lighting calculation.
                float f = acc.getValue({x, y, z});
                // Display a signed distance field as its anti-aliased interior.
                if (surface)
                    f = std::clamp(.5f - 20 * f, 0.f, 1.f);
                if (f > 0)
                    v.density[((z - base.z()) * g.ny + y - base.y()) * g.nx + x - base.x()] = f;
            }
    });
    return v;
}
} // namespace cloud
