#pragma once

namespace noise {
// 3D simplex gradient noise. Integer hashes keep the field deterministic.
float simplex(float x, float y, float z);
} // namespace noise
