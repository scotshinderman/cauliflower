// The atmospheric solver. Kernels that extend it can include this file.
#include <metal_stdlib>
using namespace metal;
#include "pressure.metal"
#include "bomex.metal"
#include "face.metal"
#include "flow.metal"
