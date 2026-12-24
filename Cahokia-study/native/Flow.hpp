#pragma once
#include "NodeComputeTypes.hpp"
#include <simd/simd.h>

namespace billowy {
using F3 = simd_float3;
// One scaled term of a displacement and the running total.
struct FlowStep {
    F3 term, total;
};
// Zero phase only. The scalar columns of each lattice Jacobian supply
// three gradient fields. Interpolate the corner dot products in XYZ order.
class Flow : public nodecompute::FlowTable {
  public:
    static constexpr int octaves = 7;

    explicit Flow(const char *path);
    F3 noise(F3 p) const;
    // World XYZ -> summed XYZ offset for sampling the coarse noise field.
    // Also fills one step per octave if steps is given. The wisps use noise()
    // directly with their own schedule and convert to voxel backtraces.
    F3 displacement(F3 p, float scale, float amplitude, FlowStep *steps = nullptr) const;
};

// The table named by CAHOKIA_FLOW_BASIS, or null if it is not set.
const Flow *selectedFlow();
} // namespace billowy
