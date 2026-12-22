#pragma once
#include "Flow.hpp"
#include "Fog.hpp"
#include "Mountain.hpp"
#include <filesystem>
#include <iostream>
#include <openvdb/tree/LeafManager.h>
#include <tbb/parallel_for.h>

namespace hero {
using basic::fog::Grid;
using Coord = openvdb::Coord;
using F3 = billowy::F3;
namespace fs = std::filesystem;
inline float unit(float x) { return std::clamp(x, 0.f, 1.f); }
// Stage files contain one scalar density FloatGrid. Preserve signed values
// through processing, including the negative fringe left by sharpening.
inline void save(Grid::Ptr g, fs::path path) {
    g->setName("density");
    g->tree().prune();
    openvdb::io::File out(path.string());
    out.write(openvdb::GridPtrVec{g});
    out.close();
    std::cout << path.filename() << " " << g->activeVoxelCount() << " voxels\n" << std::flush;
}
template <class F> void edit(Grid &grid, F fn) {
    grid.tree().voxelizeActiveTiles();
    openvdb::tree::LeafManager<Grid::TreeType> leaves(grid.tree());
    leaves.foreach ([&](auto &leaf, size_t) {
        for (auto it = leaf.beginValueOn(); it; ++it) {
            float v = fn(it.getCoord(), *it);
            it.setValue(v);
            if (v == 0)
                it.setValueOff();
        }
    });
}
struct Planes {
    // The HIP uses world Y projection, so evaluate each mask once per XZ column.
    int xmin, zmin, nz, nx;
    float dx;
    std::vector<float> lower, upper;
    Planes(const Grid &grid, const basic::Mountain &noise);
    int index(int x, int z) const { return (x - xmin) * nz + z - zmin; }
    float mask(int x, int y, int z) const { return unit(upper[index(x, z)] - y * dx); }
};
void clips(const fs::path &, const basic::Mountain &, Grid::Ptr);
void wisps(const fs::path &, const basic::Mountain &, const billowy::Flow &);
void finish(const fs::path &);
} // namespace hero
