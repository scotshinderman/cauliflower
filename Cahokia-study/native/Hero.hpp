#pragma once
#include "Flow.hpp"
#include "Fog.hpp"
#include "Mountain.hpp"
#include <filesystem>
#include <functional>
#include <vector>

namespace hero {
using basic::fog::Grid;
using Coord = openvdb::Coord;
using F3 = billowy::F3;
namespace fs = std::filesystem;
// Clamps to 0..1.
float unit(float x);
// Stage files contain one scalar density FloatGrid. Preserve signed values
// through processing, including the negative fringe left by sharpening.
void save(Grid::Ptr g, fs::path path);
// Replaces every active value in parallel. Zeros become inactive.
void edit(Grid &grid, const std::function<float(Coord, float)> &fn);
struct Planes {
    // The HIP uses world Y projection, so evaluate each mask once per XZ column.
    int xmin, zmin, nz, nx;
    float dx;
    std::vector<float> lower, upper;
    Planes(const Grid &grid, const basic::Mountain &noise);
    int index(int x, int z) const;
    float mask(int x, int y, int z) const;
};
void clips(const fs::path &, const basic::Mountain &, Grid::Ptr);
void wisps(const fs::path &, const basic::Mountain &, const billowy::Flow &);
void finish(const fs::path &);
} // namespace hero
