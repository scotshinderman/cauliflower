#pragma once
#include "Flow.hpp"
#include "Warp.hpp"

namespace billowy {
// Independent simplex lattice, used when no XNoise table is selected.
Sample simplex(V p);
// Only the two presets in basic_billowy_cloud.hip. The first shrinks
// its feature size and amplitude together. The second runs once.
struct BillowyPreset {
    float amplitude, scale, offset, gamma;
    float reach; // Conservative bound on the outward displacement.
    BillowyPreset(bool fine, int pass);
};
struct Displacement : BillowyPreset {
    const XNoise4 *basis;
    const Flow *flow;
    bool detail;
    Displacement(bool fine, int pass);
    V legacyAdvect(V p) const;
    V advect(V p) const;
    float shape(float v) const;
    float field(V p, float layer) const;
    // Input is a closest surface point in scene units. The fourth component
    // selects a noise layer inside field(). Return a scalar offset before the
    // caller applies history, amplitude and conversion to voxel units.
    float operator()(V surface) const;
};
} // namespace billowy
