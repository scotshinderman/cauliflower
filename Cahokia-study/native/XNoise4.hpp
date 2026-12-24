#pragma once
#include "NodeComputeTypes.hpp"
#include <simd/simd.h>

namespace billowy {
using V = simd_float4;
using I = simd_int4;
struct Sample {
    float value;
    V gradient;
};

// Local HDK lookup data shared with Mountain. Only the first gradient
// channel is needed for scalar noise. No Houdini libraries at runtime.
class XNoise4 : public nodecompute::BasisTable {
  public:
    explicit XNoise4(const char *file);
    // Inputs in noise space. Return the raw VEX value and its derivative
    // with respect to the original four coordinates, before efit.
    Sample operator()(V p) const;
};

// The table named by CAHOKIA_XNOISE_BASIS, or null if it is not set. Read once
// per CLI process. No implicit dependency on a Downloads folder.
const XNoise4 *selectedBasis();
} // namespace billowy
