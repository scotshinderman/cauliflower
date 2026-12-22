#pragma once
#include "Fog.hpp"

namespace billowy {
using basic::fog::Grid;
void clip5(Grid &);
Grid::Ptr profile(const Grid &, bool finalPass);
// Diagnostic entry point runs exactly one coarse pass and retains its surface.
Grid::Ptr firstPass(const Grid &, Grid::Ptr &surface);
openvdb::Vec3d gradient(const Grid::ConstAccessor &, const openvdb::Vec3d &);
Grid::Ptr displace(const Grid &, bool detail);
} // namespace billowy
