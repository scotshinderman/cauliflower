#pragma once
#include "Basic.hpp"
#include <openvdb/openvdb.h>
namespace basic::fog {
using Grid = openvdb::FloatGrid;
struct DensityError {
    double overlap, mean, maximum;
};
Grid::Ptr raster(const Points &, float scale);
Grid::Ptr read(const std::string &);
DensityError measure(const Grid &, const Grid &);
std::string metrics(const Grid &, const Grid &);
} // namespace basic::fog
