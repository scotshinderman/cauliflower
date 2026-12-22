#include "Cloud.hpp"
#include "Mask.hpp"
#include <map>
#include <openvdb/openvdb.h>
#include <openvdb/tools/Interpolation.h>
#include <tbb/parallel_for.h>

namespace cloud {
namespace {
using Source = openvdb::FloatGrid;
Source::Ptr loadDensity(const std::string &path) {
    openvdb::initialize();
    openvdb::io::File file(path);
    file.open();
    auto g = openvdb::gridPtrCast<Source>(file.readGrid("density"));
    if (!g || !g->transform().isLinear() || g->background() != 0)
        throw std::runtime_error("Expected a linear float fog grid with vacuum background");
    // The supplied half/quarter grids have an isotropic, untranslated transform.
    for (int axis = -1; axis < 3; axis++) {
        openvdb::Vec3d v(0.);
        if (axis >= 0)
            v[axis] = 1;
        if ((g->indexToWorld(v) - v * g->voxelSize()[0]).length() > 1e-7)
            throw std::runtime_error("Expected the Disney grid coordinate system");
    }
    return g;
}

// Cache nonempty scanline spans in draft mode. A change to a single piece
// reuses the other ten, including after toggling an input off and back on.
struct Row {
    size_t start = 0;
    std::vector<float> data;
};
struct Cache {
    Part part;
    double mask;
    bool guide;
    std::vector<Row> rows;
    size_t used, stamp;
    // The default mask never matches a recipe.
    Cache() : Cache(Part{}, -1, false) {}
    Cache(const Part &p, double m, bool g) {
        part = p;
        mask = m;
        guide = g;
        used = stamp = 0;
    }
    void measure() {
        used = sizeof(Cache) + rows.capacity() * sizeof(Row) + part.name.capacity();
        for (const auto &row : rows)
            used += row.data.capacity() * sizeof(float);
    }
};

void rasterize(const Source &source, const Part &p, double strength, bool guide, Volume &output,
               Cache *cache) {
    const auto &a = output.grid;
    const int nx = a.nx, ny = a.ny, nz = a.nz;
    const double d = a.spacing, h = 1 / source.voxelSize()[0];
    const double c = cos(p.angle * M_PI / 180), s = sin(p.angle * M_PI / 180);
    const double radius = std::min({p.rx * abs(p.sx), p.ry * abs(p.sy), p.rz * abs(p.sz)});
    const double reach = std::min(.21, 12. / radius) * strength;
    const double limit = 1 + .65 * reach;
    const bool skirt =
        p.name == "west" || p.name == "balcony" || p.name == "step" || p.name == "flank";
    if (cache)
        cache->rows.resize(ny * nz);
    tbb::parallel_for(0, nz, [&](int k) {
        auto acc = source.getConstAccessor();
        double z = (a.corner[2] + (k + .5) * d - p.z) / p.sz;
        if (abs(z) > limit * p.rz)
            return;
        std::vector<float> line(nx);
        for (int j = 0; j < ny; j++) {
            double y = a.corner[1] + (j + .5) * d - p.y;
            if (abs(y) > limit * (abs(c * p.ry * p.sy) + abs(s * p.rx * p.sx)))
                continue;
            int first = nx, last = -1;
            auto offset = (k * ny + j) * nx;
            if (cache)
                std::fill(line.begin(), line.end(), 0.f);
            for (int i = 0; i < nx; i++) {
                // Inverse placement. A negative X scale mirrors the spire.
                double x = a.corner[0] + (i + .5) * d - p.x;
                double u = (x * c + y * s) / p.sx, v = (y * c - x * s) / p.sy;
                double r = u * u / (p.rx * p.rx) + v * v / (p.ry * p.ry) + z * z / (p.rz * p.rz);
                if (r >= limit * limit)
                    continue;
                double Y = p.v + v;
                if (skirt) {
                    // Compress the lower attachment to expose the natural edge.
                    double below = std::max(0., -v - 29);
                    Y -= below * below * .003;
                }
                // Assembly (U,V,W) corresponds to Disney (-Z,Y,X).
                auto q = openvdb::Vec3d(p.w + z, Y, -p.u - u) * h;
                float b = openvdb::tools::BoxSampler::sample(acc, q);
                if (b <= 0)
                    continue;
                double depth = 1 - sqrt(r);
                if (strength > 0 && depth < p.fade + reach) {
                    float mask = cut::ramp(b * 5) * cut::ramp((p.fade + reach - depth) / p.fade);
                    depth += reach * mask *
                             cut::shift(x, y, z * p.sz, std::clamp(radius * .47, 16., 36.));
                }
                double t = std::clamp(depth / p.fade, 0., 1.);
                float value = float((guide ? 1.f : b) * t * t * (3 - 2 * t));
                if (value <= 0)
                    continue;
                if (cache) {
                    first = std::min(first, i);
                    last = i;
                    line[i] = value;
                } else {
                    float &out = output.density[offset + i];
                    out = std::max(out, value);
                }
            }
            if (cache && first <= last) {
                auto &row = cache->rows[k * ny + j];
                row.start = offset + first;
                row.data.assign(line.begin() + first, line.begin() + last + 1);
            }
        }
    });
}
} // namespace
struct Assembly::Impl {
    Source::Ptr source;
    std::map<std::string, Cache> cache;
    size_t bytes, clock, hits;
    explicit Impl(const std::string &path) {
        source = loadDensity(path);
        bytes = clock = hits = 0;
    }
    // Evict whole outputs. The VDB, the one in-flight raster and GPU working
    // textures are separate from this budget. No per-node full 3D textures.
    void evict() {
        while (bytes > Assembly::budget && !cache.empty()) {
            auto lru = std::min_element(cache.begin(), cache.end(), [](auto &a, auto &b) {
                return a.second.stamp < b.second.stamp;
            });
            bytes -= lru->second.used;
            cache.erase(lru);
        }
    }
};
Assembly::Assembly(const std::string &path) : impl(std::make_shared<Impl>(path)) {}
void Assembly::clearCache() {
    impl->cache.clear();
    impl->bytes = 0;
}
size_t Assembly::cachedBytes() const { return impl->bytes; }
size_t Assembly::hits() const { return impl->hits; }
Volume Assembly::build(const Recipe &r, Grid grid, bool guide) {
    validate(r);
    if (grid != Grid{} && grid != Grid::draft())
        throw std::runtime_error("Unknown assembly grid");
    if (grid == Grid{})
        clearCache();
    Volume result{grid, std::vector<float>(grid.count())};
    for (const auto &p : r.parts) {
        if (!p.enabled)
            continue;
        if (grid.nx != 400) {
            rasterize(*impl->source, p, r.mask, guide, result, nullptr);
            continue;
        }
        auto &cache = impl->cache[p.name];
        if (cache.part != p || cache.mask != r.mask || cache.guide != guide) {
            impl->bytes -= cache.used;
            cache = {};
            Cache fresh(p, r.mask, guide);
            rasterize(*impl->source, p, r.mask, guide, result, &fresh);
            fresh.measure();
            cache = std::move(fresh);
            impl->bytes += cache.used;
        } else
            ++impl->hits;
        cache.stamp = ++impl->clock;
        for (auto &row : cache.rows) {
            float *dst = result.density.data() + row.start;
            for (float v : row.data) {
                *dst = std::max(*dst, v);
                ++dst;
            }
        }
        impl->evict();
    }
    return result;
}
} // namespace cloud
