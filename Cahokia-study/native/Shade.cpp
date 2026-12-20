#include "Fog.hpp"
#include <tbb/parallel_for.h>
namespace basic {
using namespace fog;
// One Houdini unit maps to ten renderer units. Direct integer sampling
// preserves the native voxel centers, including the floor at y = 0.
static cloud::Image shade(const Grid &src, bool top, cloud::Renderer &gpu) {
    auto box = src.evalActiveVoxelBoundingBox();
    int low = top ? box.min().y() : box.min().z();
    int high = top ? box.max().y() : box.max().z();
    cloud::Grid g{800, 500, high - low + 3, .5};
    cloud::Volume v{g, std::vector<float>(g.count())};
    tbb::parallel_for(0, g.nx, [&](int x) {
        if (x - 400 < box.min().x() || x - 400 > box.max().x())
            return;
        auto acc = src.getConstAccessor();
        for (int y = box.min().y(); y <= box.max().y(); y++) {
            for (int z = box.min().z(); z <= box.max().z(); z++) {
                int j = top ? 249 - z : y + 100, k = (top ? y : z) - low + 1;
                if (j >= 0 && j < g.ny)
                    v.density[(k * g.ny + j) * g.nx + x] =
                        acc.getValue(openvdb::Coord(x - 400, y, z));
            }
        }
    });
    gpu.upload(std::move(v));
    return gpu.draw({800});
}
Pair compareFog(const Points &pts, const std::string &path, float scale, bool top,
                cloud::Renderer &gpu) {
    auto a = read(path), b = raster(pts, scale);
    auto stats = metrics(*a, *b);
    auto left = shade(*a, top, gpu);
    // Render both grids as a
    // check on grid alignment, independent of the density metric.
    auto right = shade(*b, top, gpu);
    gpu.reset();
    return {std::move(left), std::move(right), stats};
}
} // namespace basic
