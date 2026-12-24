#include "Hero.hpp"
#include "NodeCompute.hpp"
#include <algorithm>
#include <cmath>
#include <iostream>
#include <vector>
#include <openvdb/tools/Dense.h>
#include <openvdb/tools/MeshToVolume.h>
#include <openvdb/tools/VolumeToMesh.h>
#include <tbb/parallel_for.h>

namespace hero {
using Dense = openvdb::tools::Dense<float>;

// Wind reaches full strength one world unit outside the 0.001 surface.
// Only a 21-voxel exterior band is needed after saturating that distance.
// convertvdb6 and vdbfrompolygons2. Extract the clipped fog contour as
// triangles and quads, then return a signed distance FloatGrid in scene units.
// Only the exterior distance drives the wind, so the interior band is narrow.
static Grid::Ptr windDistance(const Grid &g) {
    std::vector<openvdb::Vec3s> pts;
    std::vector<openvdb::Vec3I> tri;
    std::vector<openvdb::Vec4I> quad;
    openvdb::tools::volumeToMesh(g, pts, tri, quad, .001);
    return openvdb::tools::meshToSignedDistanceField<Grid>(g.transform(), pts, tri, quad, 21.f,
                                                           3.f);
}
static Grid::Ptr sparse(const Dense &field, const Grid &src) {
    auto g = Grid::create();
    g->setTransform(src.transform().copy());
    g->setGridClass(openvdb::GRID_FOG_VOLUME);
    openvdb::tools::copyFromDense(field, *g, 0.f);
    return g;
}
struct Backtrace {
    float x, y, z;
};
// Cloud Wispy Noise. cloudclip1.vdb supplies the wind surface and the input
// fog is volumenoisefog1.vdb. Transport only the lower band, using dense
// scratch grids, then write cloudwispynoise1.vdb as sparse scalar density.
void wisps(const fs::path &dir, const basic::Mountain &noise, const billowy::Flow &flow) {
    auto clip = basic::fog::read(dir / "cloudclip1.vdb");
    Planes planes(*clip, noise);
    auto dist = windDistance(*clip);
    clip.reset();
    // Expose the exact narrow-band surface used by the native wisp branch.
    dist->setName("surface");
    openvdb::io::File surfaceFile((dir / "vdbfrompolygons2.vdb").string());
    surfaceFile.write(openvdb::GridPtrVec{dist});
    surfaceFile.close();
    auto fog = basic::fog::read(dir / "volumenoisefog1.vdb");
    auto box = fog->evalActiveVoxelBoundingBox();
    box.expand(141);
    // Only the padded clip mask can move density. Outside the mask the
    // source is zero. Preserve the small interval above the last base voxel.
    box.min().y() = -99;
    box.max().y() = 80;
    if (nodegpu::enabled()) {
        save(nodegpu::wisps(*fog, *dist, box, planes, flow), dir / "cloudwispynoise1.vdb");
        return;
    }
    Dense a(box, 0.f), b(box, 0.f);
    openvdb::tools::copyToDense(*fog, a);
    std::vector<Backtrace> offsets(box.volume());
    auto lo = box.min(), hi = box.max();
    auto index = [&](int x, int y, int z) { return a.coordToOffset(Coord(x, y, z)); };
    tbb::parallel_for(lo.x(), hi.x() + 1, [&](int x) {
        auto sdf = dist->getConstAccessor();
        for (int z = lo.z(); z <= hi.z(); z++) {
            auto k = planes.index(x, z);
            float limit = planes.upper[k];
            for (int y = lo.y(); y <= hi.y() && y * .05f < limit; y++) {
                F3 q = F3{float(x), float(y), float(z)} * .025f;
                float weight = 1;
                F3 vel = {};
                // Eight flow octaves plus the VOP's residual filter sample.
                for (int j = 0; j <= 8; j++) {
                    vel += weight * (flow.noise(q) - .5f);
                    weight *= .5f;
                    q *= 2;
                }
                vel *= F3{25.f / 6, 8.75f / 6, 25.f / 6};
                vel.x += .35f * unit(sdf.getValue(Coord(x, y, z)));
                // Mask the field near the body and convert scene units to
                // backward offsets in voxels at the preset spacing of 0.05.
                vel *= -20 * unit(limit - y * .05f);
                offsets[index(x, y, z)] = {vel.x, vel.y, vel.z};
            }
        }
    });
    dist.reset();
    std::cerr << "Wind and flow ready\n";
    // One iteration, six sequential trilinear backtraces. The velocity is
    // time-independent in this preset so all passes share the same field.
    for (int step = 0; step < 6; step++) {
        Dense &src = step % 2 ? b : a, &dst = step % 2 ? a : b;
        tbb::parallel_for(lo.x(), hi.x() + 1, [&](int i) {
            for (int j = lo.y(); j <= hi.y(); j++)
                for (int k = lo.z(); k <= hi.z(); k++) {
                    auto offset = index(i, j, k);
                    auto d = offsets[offset];
                    float x = i + d.x, y = j + d.y, z = k + d.z;
                    auto &result = dst.data()[offset];
                    if (x < lo.x() || y < lo.y() || z < lo.z() || x >= hi.x() || y >= hi.y() ||
                        z >= hi.z()) {
                        result = 0;
                        continue;
                    }
                    int u = std::floor(x), v = std::floor(y), w = std::floor(z);
                    auto row = [&](int ix, int iy) {
                        auto p = src.data() + index(ix, iy, w);
                        return p[0] + (z - w) * (p[1] - p[0]);
                    };
                    auto plane = [&](int ix) {
                        float r = row(ix, v);
                        return r + (y - v) * (row(ix, v + 1) - r);
                    };
                    float r = plane(u);
                    result = r + (x - u) * (plane(u + 1) - r);
                }
        });
        std::cerr << "Substep " << step + 1 << "\n";
    }
    save(sparse(a, *fog), dir / "cloudwispynoise1.vdb");
}
} // namespace hero
