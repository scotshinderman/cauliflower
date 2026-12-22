#include "NetworkVolume.hpp"
#include <filesystem>
#include <fstream>
#include <openvdb/openvdb.h>
#include <openvdb/tools/Interpolation.h>
#include <sstream>
#include <tbb/parallel_for.h>

namespace network {
Result render(const std::string &path, bool disney, cloud::Renderer &gpu,
              const std::string &exportDir) {
    openvdb::initialize();
    openvdb::io::File file(path);
    file.open();
    auto src = openvdb::gridPtrCast<openvdb::FloatGrid>(file.readGrid("density"));
    file.close();
    if (!src || src->empty() || !src->hasUniformVoxels())
        throw std::runtime_error("Expected a nonempty uniform float density grid");
    auto box = src->evalActiveVoxelBoundingBox();
    auto dim = box.dim();
    Result result;
    auto add = [&](std::string key, auto value) {
        std::ostringstream s;
        s << value;
        result.attributes.emplace_back(key, s.str());
    };
    add("File", std::filesystem::path(path).filename().string());
    add("Grid", src->getName());
    add("Type", src->valueType());
    add("Class", src->gridClassToString(src->getGridClass()));
    add("Voxel size", src->voxelSize()[0]);
    add("Active voxels", src->activeVoxelCount());
    add("Dimensions", dim);
    add("Minimum index", box.min());
    add("Maximum index", box.max());
    add("Background", src->background());
    add("View axes", disney ? "−Z, Y, X" : "X, Y, Z");
    // Fit each uncut asset in the same orthographic window. Keep density
    // values, pixel exposure, extinction, sun direction and march step fixed.
    const double scale = std::max(dim[disney ? 2 : 0] / 736., dim.y() / 460.);
    const int depth = int(std::ceil(dim[disney ? 0 : 2] / scale)) + 4;
    if (depth > 900)
        throw std::runtime_error("Preview exceeds depth budget");
    cloud::Grid g{800, 500, depth, .48};
    cloud::Volume volume{g, std::vector<float>(g.count())};
    const auto center = box.getCenter();
    tbb::parallel_for(0, depth, [&](int z) {
        auto acc = src->getConstAccessor();
        double w = (z + .5 - depth * .5) * scale;
        for (int y = 0; y < 500; y++) {
            double v = (y - 249.5) * scale;
            if (std::abs(v) > dim.y() * .5 + 1)
                continue;
            for (int x = 0; x < 800; x++) {
                double u = (x - 399.5) * scale;
                auto ijk = center + (disney ? openvdb::Vec3d(w, v, -u) : openvdb::Vec3d(u, v, w));
                volume.density[(z * 500 + y) * 800 + x] =
                    openvdb::tools::BoxSampler::sample(acc, ijk);
            }
        }
    });
    src.reset();
    if (!exportDir.empty()) {
        // Mitsuba VOL v3. Share exactly the viewer's float grid and voxel centers.
        std::ofstream f(exportDir + "/density.vol", std::ios::binary);
        int header[] = {1, g.nx, g.ny, g.nz, 1};
        float bounds[] = {
            0, 0, 0, float(g.nx * g.spacing), float(g.ny * g.spacing), float(g.nz * g.spacing)};
        f.write("VOL\3", 4)
            .write((char *)header, sizeof header)
            .write((char *)bounds, sizeof bounds);
        f.write((char *)volume.density.data(), g.count() * sizeof(float));
        f.close();
        if (!f)
            throw std::runtime_error("Failed to export density");
    }
    gpu.upload(std::move(volume));
    result.shaded = gpu.draw({1200});
    result.slice = gpu.draw({800, -1, .5f});
    if (exportDir.empty())
        gpu.reset();
    return result;
}
} // namespace network
