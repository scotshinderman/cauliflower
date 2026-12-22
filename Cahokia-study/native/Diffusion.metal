// A transport-corrected diffusion approximation for multiply scattered sunlight.
// Each density brick hosts 2^3 cells, four density samples wide per axis.
// The 26 outgoing intensities are solve scratch. Only the mean, first moment
// and measured local escape statistic survive into the path tracer.
constant int3 coarseExtent = int3(cropX, cropY, cropZ) / cellWidth;
constant constexpr float escapeLimit = .30f;
constant constexpr int probeSteps = 12;

inline int3 cellOffset(uint i) {
    return int3((i / (cellsAcross * cellsAcross)) % cellsAcross, (i / cellsAcross) % cellsAcross,
                i % cellsAcross);
}
inline int3 cornerOffset(uint i) { return int3(i / 4, (i / 2) % 2, i % 2); }

inline int coarseIndex(device const int *pages, int3 p) {
    if (any(p < 0) || any(p >= coarseExtent))
        return -1;
    int id = pages[pageIndex(p / cellsAcross + cropPage)] - 1;
    if (id < 0)
        return -1;
    int3 subcell = p % cellsAcross;
    return ((id * cellsAcross + subcell.x) * cellsAcross + subcell.y) * cellsAcross + subcell.z;
}
inline int3 linkOffset(int k) {
    int j = k + (k >= int(directions / 2));
    return int3(j / 9, (j / 3) % 3, j % 3) - 1;
}
// Equal solid angle within each symmetry class (26-point sphere quadrature).
inline float angularWeight(int rank) {
    return rank == 1 ? 1.f / 21 : rank == 2 ? 4.f / 105 : 9.f / 280;
}
kernel void diffusionOrigins(device const int *pages, device int4 *origins,
                             uint i [[thread_position_in_grid]]) {
    int id = pages[i] - 1;
    if (id >= 0)
        origins[id] = int4((pageAt(i) - cropPage) * cellsAcross, 0);
}
kernel void diffusionMedium(texture3d<float> atlas [[texture(0)]], device const int *pages,
                            device const int4 *origins, device Medium *medium, device int *links,
                            constant float &extinction, constant float4 &sunDirection,
                            uint i [[thread_position_in_grid]]) {
    int3 cell = origins[i / cellsPerBrick].xyz + cellOffset(i);
    bool valid = all(cell >= 0) && all(cell < coarseExtent);
    float3 p = (float3(cell) + .5f) * cellWidth;
    float3 n = float3(cropSize);
    PreviewDensity density = {atlas, pages};
    float sigma = extinction * (1 - cloudG);
    // Eight trilinear queries integrate the 64 voxel centers in this cell.
    float rho = 0;
    if (valid)
        for (int j = 0; j < 8; ++j) {
            float3 h = (float3(cornerOffset(j)) - .5f) * (cellWidth * .5f);
            rho += density.sample(linearVolume, (p + h) / n).x * .125f;
        }
    float tau = 0;
    if (valid && rho > 0) {
        float3 sun = normalize(sunDirection.xyz);
        for (float t = 1; tau < 16; t += 2) {
            float3 q = p + t * sun;
            if (any(q < 0) || any(q >= n))
                break;
            tau += 2 * sigma * density.sample(linearVolume, q / n).x;
        }
    }
    float escape2 = 0;
    for (uint k = 0; k < directions; ++k) {
        int3 h = linkOffset(k);
        int rank = int(dot(float3(h), float3(h)));
        // A vacuum gap transmits the intensity of the next occupied cell.
        int neighbor = -1;
        if (valid)
            for (int3 q = cell + h; all(q >= 0) && all(q < coarseExtent); q += h) {
                neighbor = coarseIndex(pages, q);
                if (neighbor >= 0)
                    break;
            }
        links[i * directions + k] = neighbor;
        // RMS transmittance emphasizes open sectors. Limit the probe length
        // so a distant tower cannot make an exposed shoulder appear enclosed.
        float optical = 0;
        if (valid && rho > 0)
            for (int j = 0; j < probeSteps; ++j) {
                float3 q = p + ((j + .5f) * cellWidth) * normalize(float3(h));
                if (any(q < 0) || any(q >= n))
                    break;
                optical += cellWidth * sigma * density.sample(linearVolume, q / n).x;
            }
        escape2 += angularWeight(rank) * exp(-2 * optical);
    }
    float3 tr = exp(-.5f * cellWidth * sigma * rho * sqrt(float3(1, 2, 3)));
    medium[i] = {float4(tr, rho > 0 ? exp(-tau) / (4 * M_PI_F) : 0.f), sqrt(escape2)};
}

// Isotropic source iteration. In the optically thick limit the symmetric
// exchanges diffuse energy. Empty cells pass it straight through. Eliminate
// the local half-cell self term analytically to preserve a constant field.
kernel void diffuseLight(device const Medium *medium, device const int *links,
                         device const float *src, device float *dst, device DiffuseCell *field,
                         constant uint &last, constant float4 &sunDirection,
                         uint i [[thread_position_in_grid]]) {
    Medium m = medium[i];
    float incoming[directions];
    float sum = m.transmission.w, norm = 0;
    float3 flux = last ? normalize(sunDirection.xyz) * sum : float3(0);
    for (uint k = 0; k < directions; ++k) {
        int neighbor = links[i * directions + k];
        float v = neighbor < 0 ? 0 : src[neighbor * directions + k];
        incoming[k] = v;
        float3 h = float3(linkOffset(k));
        int rank = int(dot(h, h));
        float w = angularWeight(rank) * m.transmission[rank - 1];
        sum += w * v;
        norm += w;
        if (last)
            flux += normalize(h) * w * v;
    }
    float mean = sum / norm;
    if (last) {
        field[i] = {float4(mean, flux), m.escape};
        return;
    }
    for (uint k = 0; k < directions; ++k) {
        float3 h = float3(linkOffset(k));
        float t = m.transmission[int(dot(h, h)) - 1];
        dst[i * directions + k] = mix(mean, incoming[k], t * t);
    }
}

// Reject the diffuse closure on exposed cells. Interpolate in the original
// viewer coordinate system, crossing brick boundaries via the page table.
inline float diffuseTail(device const DiffuseCell *field, device const int *pages, float3 p,
                         float3 incoming) {
    float3 q = p / cellWidth - .5f;
    int3 lo = int3(floor(q));
    float3 f = fract(q);
    float4 light = 0;
    float escape = 0;
    for (int j = 0; j < 8; ++j) {
        int3 h = cornerOffset(j);
        int id = coarseIndex(pages, lo + h);
        float3 a = mix(1 - f, f, float3(h));
        float w = a.x * a.y * a.z;
        escape += w * (id < 0 ? 1.f : field[id].escape);
        if (id >= 0)
            light += w * field[id].light;
    }
    if (escape > escapeLimit)
        return -1;
    // First angular moment retains a residual preference for the sunlit side.
    return max(0.f, light.x + 3 * cloudG * dot(incoming, light.yzw));
}
