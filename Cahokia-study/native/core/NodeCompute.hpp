#pragma once
#include "Fog.hpp"
#include "Flow.hpp"
#include <cstdlib>
#include <string_view>

namespace hero { struct Planes; }
namespace nodegpu {
using basic::fog::Grid;
inline bool enabled() {
    auto mode = std::getenv("CAHOKIA_NODES");
    return mode && std::string_view(mode) == "metal";
}
Grid::Ptr wisps(const Grid &, const Grid &, const openvdb::CoordBBox &,
                const hero::Planes &, const billowy::Flow &);
void billow(const Grid &source, const Grid &sdf, const Grid *history, Grid &next,
            Grid &memory, int pass, bool detail);
}
