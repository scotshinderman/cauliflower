// Project absolute 3D density differences along the preview camera's rays.
// Split errors by input density across the output support.
#include "Fog.hpp"
#include <filesystem>
#include <fstream>
#include <iostream>
#include <tbb/parallel_for.h>
#include <vector>
using namespace basic::fog;
namespace fs = std::filesystem;
struct Stats {
    double sum = 0, ref = 0, test = 0, err[5] = {};
    size_t count[5] = {};
};
int commandDifference(int argc, char **argv) {
    if (argc != 2)
        return 1;
    fs::path dir = argv[1];
    auto h = read(dir / "houdini.vdb"), n = read(dir / "native.vdb");
    auto src = read(dir.parent_path() / "reference/cloudadjustdensityprofile1.vdb");
    if (h->transform() != n->transform() || h->transform() != src->transform())
        return 2;
    auto bounds = h->evalActiveVoxelBoundingBox();
    bounds.expand(n->evalActiveVoxelBoundingBox());
    if (!openvdb::CoordBBox({-400, -100, -225}, {399, 399, 224}).isInside(bounds))
        return 3;
    std::vector<Stats> rows(800);
    std::vector<float> proj(800 * 500);
    tbb::parallel_for(0, 800, [&](int i) {
        auto a = h->getConstAccessor(), b = n->getConstAccessor(), s = src->getConstAccessor();
        auto &r = rows[i];
        for (int j = 0; j < 500; j++)
            for (int z = bounds.min().z(); z <= bounds.max().z(); z++) {
                openvdb::Coord p(i - 400, 399 - j, z);
                float u = a.getValue(p), v = b.getValue(p);
                double e = std::abs(u - v);
                r.sum += e;
                r.ref += u;
                r.test += v;
                if (u == 0 && v == 0)
                    continue;
                proj[j * 800 + i] += e;
                float input = s.getValue(p);
                int group = input == 0 ? 0 : input < .5 ? 1 : input < .9 ? 2 : input <= 1 ? 3 : 4;
                r.err[group] += e;
                r.count[group]++;
            }
    });
    Stats all;
    for (auto &r : rows) {
        all.sum += r.sum;
        all.ref += r.ref;
        all.test += r.test;
        for (int j = 0; j < 5; j++) {
            all.err[j] += r.err[j];
            all.count[j] += r.count[j];
        }
    }
    std::cout << "mass_ratio " << all.test / all.ref << " absolute_error " << all.sum << '\n';
    for (int j = 0; j < 5; j++)
        if (all.count[j])
            std::cout << j << " count " << all.count[j] << " error_fraction "
                      << all.err[j] / all.sum << " mae " << all.err[j] / all.count[j] << '\n';
    std::ofstream out(dir / "projection.f32", std::ios::binary);
    out.write(reinterpret_cast<char *>(proj.data()), proj.size() * 4);
    return !out;
}
