#pragma once
#include "Fog.hpp"
#include "Flow.hpp"

namespace hero { struct Planes; }
namespace nodegpu {
using basic::fog::Grid;
// True if CAHOKIA_NODES is "metal".
bool enabled();
Grid::Ptr wisps(const Grid &, const Grid &, const openvdb::CoordBBox &,
                const hero::Planes &, const billowy::Flow &);
void billow(const Grid &source, const Grid &sdf, const Grid *history, Grid &next,
            Grid &memory, int pass, bool detail);
}
