#ifdef BOMEX
// Trade-wind sounding in K and g/kg. Horizontal wind uses a moving frame.
#ifdef BOMEX_CALM
// Keep the moving frame and surface stress consistent with the weaker wind.
// Fixed drag coefficient gives stress proportional to wind speed squared.
constant float windFactor = .16f;
#else
constant float windFactor = 1.f;
#endif
constant float frameU = -6.68f * windFactor;
inline float2 sounding(float z) {
    float2 a(298.7f, 17), b(298.7f, 16.3f), c(302.4f, 10.7f), d(308.2f, 4.2f), e(311.85f, 3);
    return z <= 520    ? mix(a, b, z / 520)
           : z <= 1480 ? mix(b, c, (z - 520) / 960)
           : z <= 2000 ? mix(c, d, (z - 1480) / 520)
                       : mix(d, e, (z - 2000) / 1000);
}
inline float sponge(float z) {
    float a = sin(.5f * M_PI_F * saturate((z - 2400) / 600));
    return .2f * a * a;
}
// Geostrophic forcing uses plane means. Damping acts on fluctuations.
kernel void bmMeans(device const float4 *m, device const float2 *a, device float4 *means,
                    uint k [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]]) {
    threadgroup float4 sums[128];
    float4 sum = 0;
    for (int j = t; j < H; j += 128) {
        int i = k * H + j;
        sum += float4(m[i].xy, a[i]);
    }
    sums[t] = sum;
    for (int n = 64; n; n /= 2) {
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (t < uint(n))
            sums[t] += sums[t + n];
    }
    if (!t)
        means[k] = sums[0] / H;
}
inline void bmForce(device const float4 *m, device const float2 *a, constant Level *l, float4 mean, int i,
                    int above, thread float3 &dm, thread float2 &da) {
    int k = i / H;
    float z = (k + .5f) * dz, rho = l[k].rho;
    float down = .0065f * saturate(min(z / 1500, (2100 - z) / 600));
    float2 wind = mean.xy / rho + float2(frameU, 0);
    float ug = windFactor * (-10 + .0018f * z);
    dm.xy += rho * 3.76e-5f * float2(wind.y, ug - wind.x);
    dm.xy += rho * (down / dz) * (m[above].xy / l[above / H].rho - m[i].xy / rho);
    da += (down / dz) * (a[above] - a[i]);
    da.x -= 2.f / 86400 * saturate((3000 - z) / 1500);
    da.y -= 1.2e-5f * saturate((500 - z) / 200); // g/kg/s
    if (!k) {
        da += float2(.008f, .052f) / dz;
        float2 localWind = m[i].xy / rho + float2(frameU, 0);
        dm.xy -= rho * .28f * .28f * windFactor * windFactor / dz * localWind / max(length(localWind), .1f);
    }
    if (z >= 2400) {
        float rate = sponge(z);
        dm.xy -= rate * (m[i].xy - mean.xy);
        dm.z -= sponge(z + .5f * dz) * m[i].z;
        da -= rate * (a[i] - mean.zw);
    }
}
#endif
