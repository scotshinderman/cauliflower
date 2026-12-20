#include <metal_stdlib>
using namespace metal;
#include "face.metal"

kernel void reconstruct(device const float *input, device float *out, uint i [[thread_position_in_grid]]) {
    device const float *q = input + i * 9;
    out[i] = face9(q[0], q[1], q[2], q[3], q[4], q[5], q[6], q[7], q[8]);
}

// RF01 initial state. A constant-theta virtual reference approximates hydrostatic p(z).
// Output liquid water, mass density, liquid potential temperature and total water.
kernel void column(device const float *heights, device float4 *out, uint i [[thread_position_in_grid]]) {
    float z = heights[i];
    float tl = z <= 840 ? 289.f : 297.5f + pow(z - 840.f, 1.f / 3.f);
    float qt = z <= 840 ? .009f : .0015f;
    float pi = pow(1.0178f, 287.f / 1015.f) - 9.81f * z / (1015.f * 289.f * 1.00549f);
    float p = 1e5f * pow(pi, 1015.f / 287.f);
    float lo = 220, hi = 330;
    // Solve theta_l = T/pi exp(-L q_l / cp T), q_l = max(qt-qsat, 0).
    for (int j = 0; j < 22; ++j) {
        float t = (lo + hi) * .5f;
        float e = 611.2f * exp(17.67f * (t - 273.15f) / (t - 29.65f));
        float q = max(0.f, qt - .622f * (1 - qt) * e / (p - e));
        if (t * exp(-2.47e6f * q / (1015.f * t)) < tl * pi)
            lo = t;
        else
            hi = t;
    }
    float e = 611.2f * exp(17.67f * (hi - 273.15f) / (hi - 29.65f));
    float q = max(0.f, qt - .622f * (1 - qt) * e / (p - e));
    out[i] = float4(q, p / (287.f * hi * (1 + .608f * (qt - q) - q)), tl, qt);
}
