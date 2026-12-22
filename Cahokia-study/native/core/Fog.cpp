#include "Fog.hpp"
#include "Basic.hpp"
#include <iomanip>
#include <openvdb/tools/LevelSetUtil.h>
#include <openvdb/tools/ParticlesToLevelSet.h>
#include <sstream>
#include <tbb/parallel_for.h>
namespace basic {
namespace fog {
struct Particles {
    using PosType = openvdb::Vec3R;
    const Points &data;
    float scale;
    size_t size() const { return data.size(); }
    void getPos(size_t i, PosType &p) const {
        const auto &q = data[i];
        p = PosType(q.x, q.y, q.z);
    }
    void getPosRad(size_t i, PosType &p, openvdb::Real &r) const {
        getPos(i, p);
        r = data[i].r * scale;
    }
};
// VDB from Particles (vdbfromparticles1). Rasterize the union of XYZR
// spheres with radius r * scale into a three-voxel signed distance band.
// Convert in place to a scalar density FloatGrid at 0.05 scene units per voxel.
Grid::Ptr raster(const Points &points, float scale) {
    openvdb::initialize();
    auto grid = openvdb::createLevelSet<Grid>(.05f, 3);
    openvdb::tools::ParticlesToLevelSet<Grid> rasterizer(*grid);
    rasterizer.setRmin(1.5);
    rasterizer.rasterizeSpheres(Particles{points, scale});
    rasterizer.finalize(false);
    openvdb::tools::sdfToFogVolume(*grid);
    grid->setName("density");
    return grid;
}
Grid::Ptr read(const std::string &path) {
    openvdb::initialize();
    openvdb::io::File file(path);
    file.open();
    auto grid = openvdb::gridPtrCast<Grid>(file.readGrid("density"));
    if (!grid || std::abs(grid->voxelSize()[0] - .05) > 1.e-6)
        throw std::runtime_error("Unexpected reference grid");
    return grid;
}
// Compare on the union of both active bounding boxes, including background.
DensityError measure(const Grid &a, const Grid &b) {
    auto box = a.evalActiveVoxelBoundingBox();
    box.expand(b.evalActiveVoxelBoundingBox());
    struct Stats {
        double err = 0, mass = 0, overlap = 0, peak = 0;
    };
    std::vector<Stats> rows(box.dim().x());
    tbb::parallel_for(0, int(rows.size()), [&](int i) {
        auto x = a.getConstAccessor(), y = b.getConstAccessor();
        auto &r = rows[i];
        for (int j = box.min().y(); j <= box.max().y(); ++j)
            for (int k = box.min().z(); k <= box.max().z(); ++k) {
                openvdb::Coord p(i + box.min().x(), j, k);
                double u = x.getValue(p), v = y.getValue(p);
                r.err += std::abs(u - v);
                r.mass += std::max(u, v);
                r.overlap += std::min(u, v);
                r.peak = std::max(r.peak, std::abs(u - v));
            }
    });
    Stats s;
    for (auto r : rows) {
        s.err += r.err;
        s.mass += r.mass;
        s.overlap += r.overlap;
        s.peak = std::max(s.peak, r.peak);
    }
    return {s.overlap / s.mass, s.err / box.volume(), s.peak};
}
std::string metrics(const Grid &a, const Grid &b) {
    auto errors = measure(a, b);
    std::ostringstream out;
    out << "Density overlap " << std::fixed << std::setprecision(3) << 100 * errors.overlap
        << "%   /   mean |Δ| " << std::scientific << errors.mean << "   /   max " << errors.maximum;
    return out.str();
}
} // namespace fog
std::string checkFog(const Points &points, const std::string &path, float scale) {
    return fog::metrics(*fog::read(path), *fog::raster(points, scale));
}
} // namespace basic
