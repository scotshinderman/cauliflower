#include "Hero.hpp"
#include <algorithm>
#include <cmath>
#include <vector>
#include <openvdb/tools/Composite.h>
#include <openvdb/tools/Dense.h>
#include <tbb/parallel_for.h>

namespace hero {
using Dense = openvdb::tools::Dense<float>;
// Four rounds of separable one-unit averaging. Each 0.05-unit line has
// half-weight endpoints at +/-20. A prefix sum avoids a second full grid.
static void smooth(Dense &data, int axis) {
    auto dim = data.bbox().dim();
    int u = (axis + 1) % 3, v = (axis + 2) % 3, n = dim[axis];
    int stride[] = {dim.y() * dim.z(), dim.z(), 1};
    tbb::parallel_for(tbb::blocked_range<int>(0, dim[u] * dim[v], 32), [&](auto range) {
        std::vector<double> cumulative(n + 1);
        for (int i = range.begin(); i < range.end(); i++) {
            auto p = data.data() + (i / dim[v]) * stride[u] + (i % dim[v]) * stride[v];
            for (int j = 0; j < n; j++)
                cumulative[j + 1] = cumulative[j] + p[j * stride[axis]];
            auto at = [&](int k) { return cumulative[std::clamp(k, 0, n)]; };
            for (int j = 0; j < n; j++)
                p[j * stride[axis]] =
                    float((at(j + 21) + at(j + 20) - at(j - 19) - at(j - 20)) / 80.);
        }
    });
}
// Input and output files are scalar density VDBs on the same transform.
// volumewrangle2 doubles the transported fog. vdbcombine4 takes the voxelwise
// maximum with the bypassed body and removes negative density before filtering.
void finish(const fs::path &dir) {
    auto volume = basic::fog::read(dir / "cloudwispynoise1.vdb");
    edit(*volume, [](Coord, float v) { return 2 * v; });
    save(volume, dir / "volumewrangle2.vdb");
    auto body = basic::fog::read(dir / "body.vdb");
    openvdb::tools::compMax(*volume, *body);
    edit(*volume, [](Coord, float v) { return std::max(0.f, v); });
    save(volume, dir / "vdbcombine4.vdb");
    // The final conversion operates on the padded mask extent. Keep the
    // native world origin instead of renumbering voxels at the lower corner.
    auto box = volume->evalActiveVoxelBoundingBox();
    box.min().x() -= 82;
    box.max().x() += 82;
    box.min().z() -= 82;
    box.max().z() += 82;
    box.min().y() = -99;
    // convertvdb1 -> volumeblur -> convertvdb2. Keep the merged grid for
    // the original term, blur a dense copy, then store 2 * original - blur
    // as sparse HERO_CLOUD. The blur node includes this sharpening blend.
    Dense data(box, 0.f);
    openvdb::tools::copyToDense(*volume, data);
    for (int pass = 0; pass < 4; pass++)
        for (int axis = 2; axis >= 0; axis--)
            smooth(data, axis);
    tbb::parallel_for(box.min().x(), box.max().x() + 1, [&](int i) {
        auto acc = volume->getConstAccessor();
        for (int j = box.min().y(); j <= box.max().y(); j++)
            for (int k = box.min().z(); k <= box.max().z(); k++) {
                Coord p(i, j, k);
                float sharpened = 2 * acc.getValue(p) - data.getValue(p);
                data.setValue(p, std::abs(sharpened) < 1e-7f ? 0.f : sharpened);
            }
    });
    auto g = Grid::create();
    g->setTransform(volume->transform().copy());
    g->setGridClass(openvdb::GRID_FOG_VOLUME);
    volume.reset();
    openvdb::tools::copyFromDense(data, *g, 0.f);
    save(g, dir / "HERO_CLOUD.vdb");
}
} // namespace hero
