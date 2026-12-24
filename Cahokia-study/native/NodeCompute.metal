// VDB data stays Z-fastest. All positions are in global index space until
// the closest surface point is converted to scene units for noise sampling.
#include <metal_stdlib>
using namespace metal;
#include "BillowNoise.metal"
using Box = nodecompute::Box;

inline uint indexOf(int3 p, Box box) {
    int3 q = p - box.lo.xyz;
    return (q.x * box.size.y + q.y) * box.size.z + q.z;
}
inline float getValue(device const float *v, Box box, int3 p, float bg) {
    int3 q = p - box.lo.xyz;
    if (any(q < 0) || any(q >= box.size.xyz))
        return bg;
    return v[indexOf(p, box)];
}
inline float sampleGrid(device const float *v, Box box, float3 p, float bg) {
    int3 low = int3(floor(p));
    float3 f = p - float3(low);
    float row[4];
    for (int j = 0; j < 4; ++j) {
        int3 q = low + int3(j / 2, j % 2, 0);
        float a = getValue(v, box, q, bg);
        row[j] = a + f.z * (getValue(v, box, q + int3(0, 0, 1), bg) - a);
    }
    float a = row[0] + f.y * (row[1] - row[0]), b = row[2] + f.y * (row[3] - row[2]);
    return a + f.x * (b - a);
}

// One thread per slot in a dilated VDB leaf. Inactive slots never reach
// the expensive noise loop. Output is (displaced density, next-pass history).
kernel void billow(constant Params &cfg, device const int4 *origins, device const float *density,
                   device const float *dist, device const float *prior, device const Basis &basis,
                   device const FlowTable &flow, device float2 *out,
                   uint i [[thread_position_in_grid]]) {
    uint leaf = cfg.firstLeaf + i / leafVoxelCount, slot = i % leafVoxelCount;
    int3 coord = origins[leaf].xyz + int3(slot / 64, (slot / 8) % 8, slot % 8);
    uint index = leaf * leafVoxelCount + slot;
    float2 result = out[index];
    if (result.y < 0)
        return;
    float3 p = float3(coord), s = cfg.fine ? p : p * .5f;
    float d = sampleGrid(dist, cfg.sdf, s, 1e6f);
    if (abs(d) <= cfg.reach + 3 * cfg.dx || result.x > 0) {
        float3 normal;
        for (int j = 0; j < 3; ++j) {
            float3 h = 0;
            h[j] = 1;
            normal[j] =
                sampleGrid(dist, cfg.sdf, s + h, 1e6f) - sampleGrid(dist, cfg.sdf, s - h, 1e6f);
        }
        float len = length(normal);
        if (len > 0 && isfinite(d) && abs(d) < 1000) {
            normal /= len;
            float3 closest = p - normal * (d / cfg.dx);
            float prev = cfg.history.size.x ? sampleGrid(prior, cfg.history, closest, 1.f) : 1.f;
            float amount = displaceNoise(closest * cfg.dx, cfg, basis, flow) * prev;
            result = float2(
                sampleGrid(density, cfg.density, p - normal * (amount * cfg.preset.x / cfg.dx), 0),
                (amount + prev) * .5f);
        }
    }
    out[index] = result;
}

// The wisp grid includes the same padded source and upper cut as HeroTransport.
// Reuse the SDF buffer for X offsets once each voxel has read its wind mask.
using WindParams = nodecompute::WindParams;
inline int3 positionOf(uint i, Box b) {
    uint nz = b.size.z, ny = b.size.y;
    return b.lo.xyz + int3(i / (ny * nz), (i / nz) % ny, i % nz);
}
kernel void windOffsets(constant WindParams &params, device const FlowTable &table,
                        device const float *upper, device float *vx, device float *vy,
                        device float *vz, uint tid [[thread_position_in_grid]]) {
    uint i = tid + params.plane.w;
    int3 p = positionOf(i, params.box);
    float limit = upper[(p.x - params.plane.x) * params.plane.z + p.z - params.plane.y];
    float3 vel = 0;
    float mask = saturate(limit - p.y * .05f);
    if (mask > 0) {
        float3 q = float3(p) * .025f;
        float weight = 1;
        for (int j = 0; j <= 8; ++j) {
            vel += weight * flowNoise(q, table);
            weight *= .5f;
            q *= 2;
        }
        vel *= float3(25.f / 6, 8.75f / 6, 25.f / 6);
        vel.x += .35f * saturate(vx[i]);
        vel *= -20 * mask;
    }
    vx[i] = vel.x;
    vy[i] = vel.y;
    vz[i] = vel.z;
}

kernel void transportFog(constant WindParams &params, device const float *src, device float *dst,
                         device const float *vx, device const float *vy, device const float *vz,
                         uint tid [[thread_position_in_grid]]) {
    uint i = tid + params.plane.w;
    Box box = params.box;
    float3 p = float3(positionOf(i, box)) + float3(vx[i], vy[i], vz[i]);
    // Match the CPU's zero extension including the last row of each axis.
    if (any(p < float3(box.lo.xyz)) || any(p >= float3(box.lo.xyz + box.size.xyz - 1))) {
        dst[i] = 0;
        return;
    }
    dst[i] = sampleGrid(src, box, p, 0);
}
