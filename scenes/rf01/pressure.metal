// Set by Physics in physics.hpp. Lower indices belong to other shaders.
constant int N [[function_constant(10)]];
constant bool bomex [[function_constant(11)]];
constant bool swelling [[function_constant(12)]];
constant float dx [[function_constant(13)]];
constant float dz [[function_constant(14)]];
constant float windFactor [[function_constant(15)]];
constant float sensibleHeat [[function_constant(16)]];
constant float latentHeat [[function_constant(17)]];
constant float startingNoise [[function_constant(18)]];
constant float topCooling [[function_constant(19)]];
constant int H = N * N, Z = 300, B = N / 3;
struct Level {
    float rho, upper, pi, p;
};
// axis 0 and 1 are periodic horizontal directions; axis 2 is the vertical
// direction, clamped at the top and bottom.
inline int neighbor(int i, int a, int d) {
    if (a == 2)
        return clamp(i / H + d, 0, Z - 1) * H + i % H;
    int s = a == 0 ? 1 : N;
    int j = i / s % N;
    return i + ((j + d + N) % N - j) * s;
}
// Store reference-density-weighted velocities on the upper faces of each cell.
inline float divM(device const float4 *m, int i) {
    return ((m[i].x - m[neighbor(i, 0, -1)].x) + (m[i].y - m[neighbor(i, 1, -1)].y)) / dx +
           (m[i].z - (i >= H ? m[i - H].z : 0.f)) / dz;
}
inline float2 rotateC(float2 v, float phase) {
    float c, s = sincos(phase, c);
    return c * v + s * float2(-v.y, v.x);
}
// Three interleaved radix-2 transforms, then a radix-3 butterfly.
kernel void horizontal(device float2 *spec, device float4 *m, device float *p, constant int &pass,
                       // Target mass divergence.
                       device const float *swell [[buffer(4), function_constant(swelling)]],
                       uint t [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup float2 v[384]; // The widest grid.
    int s = (pass == 1 || pass == 2) ? N : 1, base = s == 1 ? g * N : g / N * H + g % N;
    float sign = pass < 2 ? -1.f : 1.f;
    for (uint r = 0; r < 3; r++) {
        int i = base + s * (3 * t + r);
        v[B * r + (reverse_bits(t) >> (N == 96 ? 27 : N == 192 ? 26 : 25))] =
            pass == 0 ? float2(divM(m, i) - (swelling ? swell[i] : 0.f), 0) : spec[i];
    }
    for (uint h = 1; h < uint(B); h *= 2) {
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint l = t; l < uint(N / 2); l += B) {
            uint j = l & (h - 1), i = 2 * l - j;
            float2 a = v[i], b = rotateC(v[i + h], sign * M_PI_F * j / h);
            v[i] = a + b;
            v[i + h] = a - b;
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (int r = 0; r < 3; r++) {
        int k = t + B * r, i = base + s * k;
        float phase = sign * 2.f * M_PI_F * k / N;
        float2 u = v[t] + rotateC(v[B + t], phase) + rotateC(v[2 * B + t], 2 * phase);
        if (pass == 3)
            p[i] = u.x / H;
        else
            spec[i] = u;
    }
}
// div(rho grad p) = div M. The constant horizontal mode has zero vertical
// mass flow after projection. Integrate that mode directly, fixing p(0)=0.
kernel void thomas(device float2 *spec, device float *c, constant Level *l,
                   uint j [[thread_position_in_grid]]) {
    float2 d = 0;
    if (!j) {
        float2 p = 0;
        for (int k = 0; k < Z; k++) {
            int i = k * H;
            d += spec[i] * dz * dz;
            spec[i] = p;
            p += d / l[k].upper;
        }
        return;
    }
    float2 a = sin(float2(j % N, j / N) * (M_PI_F / N));
    float lambda = 4 * dot(a, a) * (dz * dz / (dx * dx)), prev = 0;
    for (int k = 0; k < Z; k++) {
        int i = k * H + j;
        float lo = k ? l[k - 1].upper : 0, hi = k == Z - 1 ? 0 : l[k].upper;
        float inv = 1.f / (lambda * l[k].rho + lo * (1 - prev) + hi);
        d = (lo * d - spec[i] * (dz * dz)) * inv;
        c[i] = prev = hi * inv;
        spec[i] = d;
    }
    for (int k = Z - 2; k >= 0; k--) {
        int i = k * H + j;
        spec[i] = d = spec[i] + c[i] * d;
    }
}
inline float3 grad(device const float *p, constant Level *l, int i) {
    Level a = l[i / H];
    return float3((p[neighbor(i, 0, 1)] - p[i]) * a.rho / dx, (p[neighbor(i, 1, 1)] - p[i]) * a.rho / dx,
                  (p[neighbor(i, 2, 1)] - p[i]) * a.upper / dz);
}
kernel void correct(device float4 *m, device float *p, constant Level *l,
                    uint i [[thread_position_in_grid]]) {
    m[i].xyz -= grad(p, l, i);
}
kernel void known(device float4 *m, device float *p, constant Level *l, uint i [[thread_position_in_grid]]) {
    m[i] = float4(grad(p, l, i) + float3(sin(2 * M_PI_F * (i / N % N) / N), 0, 0), 0);
}
kernel void measure(device float4 *m, device float *out, uint i [[thread_position_in_grid]]) {
    out[i] = divM(m, i);
}
