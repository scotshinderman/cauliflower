// Compare positive extinction on the union of both world-space grid bounds.
// HERO_CLOUD uses a shifted index origin after dense volume conversion.
#include "Hero.hpp"
#include <algorithm>
#include <cmath>
#include <iomanip>
#include <stdexcept>
#include <string>
#include <vector>
namespace hero {
void compare(const fs::path &reference, const fs::path &candidate, const std::string &stage) {
    auto a = basic::fog::read(reference / (stage + ".vdb"));
    auto b = basic::fog::read(candidate / (stage + ".vdb"));
    auto shift = a->worldToIndex(b->indexToWorld(openvdb::Vec3d(0)));
    Coord delta = Coord::round(shift);
    if ((shift - delta.asVec3d()).length() > .002)
        throw std::runtime_error("Off-grid offset");
    auto box = b->evalActiveVoxelBoundingBox();
    auto ref = a->evalActiveVoxelBoundingBox();
    box.expand(ref.min() - delta);
    box.expand(ref.max() - delta);
    struct Row {
        double h = 0, n = 0, e = 0;
    };
    std::vector<Row> rows(box.dim().x());
    tbb::parallel_for(box.min().x(), box.max().x() + 1, [&](int x) {
        auto ha = a->getConstAccessor(), na = b->getConstAccessor();
        auto &r = rows[x - box.min().x()];
        for (int y = box.min().y(); y <= box.max().y(); y++)
            for (int z = box.min().z(); z <= box.max().z(); z++) {
                Coord p(x, y, z);
                float h = std::max(0.f, ha.getValue(p + delta)), n = std::max(0.f, na.getValue(p));
                r.h += h;
                r.n += n;
                r.e += std::abs(n - h);
            }
    });
    Row v;
    for (auto r : rows) {
        v.h += r.h;
        v.n += r.n;
        v.e += r.e;
    }
    std::cout << stage << ',' << (v.h + v.n - v.e) / (v.h + v.n + v.e) << ',' << v.n / v.h
              << std::endl;
}
} // namespace hero
int commandHeroMeasure(int argc, char **argv) {
    if (argc != 2 && argc != 4) {
        std::cerr << "Cahokia hero-measure ROOT  or  Cahokia hero-measure REFERENCE_DIR CANDIDATE_DIR STAGE\n";
        return 1;
    }
    std::cout << "stage,overlap,mass_ratio\n" << std::setprecision(9);
    try {
        if (argc == 4) {
            hero::compare(argv[1], argv[2], argv[3]);
            return 0;
        }
        hero::fs::path root = argv[1];
        for (auto k : {"cloudclip1", "cloudclip2", "body", "volumenoisefog1", "cloudwispynoise1",
                       "volumewrangle2", "vdbcombine4", "HERO_CLOUD"})
            hero::compare(root / "reference", root / "chain", k);
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
    return 0;
}
