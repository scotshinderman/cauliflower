// One shared topology for the entire shot. A zero page reads as background.
// Low pages are allocated first so the wind vector field only needs that prefix.
#include <metal_stdlib>
using namespace metal;
#include "LightingSettings.h"
#define CAHOKIA_SPARSE 1
#include "NodeCompute.metal"

using namespace lighting;
constant int3 pageBias = int3(biasX, biasY, biasZ);
constant int3 cropPage = int3(startX + biasX, startY + biasY, startZ + biasZ) / brick;
constant int3 cropSize = int3(cropX, cropY, cropZ);
inline int3 pageAt(uint i) {
    return int3(i / (pagesY * pagesZ), (i / pagesZ) % pagesY, i % pagesZ);
}
inline int pageIndex(int3 b) { return (b.x * pagesY + b.y) * pagesZ + b.z; }
inline int localIndex(int3 p) { return ((p.x & 7) * 8 + (p.y & 7)) * 8 + (p.z & 7); }
inline int3 voxelAt(uint i, device const int4 *origins) {
    return origins[i / CAHOKIA_LEAF_VOXEL_COUNT].xyz + int3((i >> 6) & 7, (i >> 3) & 7, i & 7);
}
inline int addressOf(device const int *pages, int3 p) {
    int3 b = (p + pageBias) >> 3;
    if (any(b < 0) || any(b >= int3(pagesX, pagesY, pagesZ)))
        return -1;
    return (pages[pageIndex(b)] - 1) * CAHOKIA_LEAF_VOXEL_COUNT + localIndex(p);
}
struct Field {
    device const int *pages;
    device const float *data;
    float get(int3 p, float bg = 0) const {
        int i = addressOf(pages, p);
        return i < 0 ? bg : data[i];
    }
    float interp(float3 p, float bg = 0, int step = 1) const {
        p /= float(step);
        int3 q = int3(floor(p));
        float3 f = p - float3(q);
        float row[4];
        for (int j = 0; j < 4; ++j) {
            int3 a = (q + int3(j / 2, j % 2, 0)) * step;
            row[j] = mix(get(a, bg), get(a + int3(0, 0, step), bg), f.z);
        }
        return mix(mix(row[0], row[1], f.y), mix(row[2], row[3], f.y), f.x);
    }
};
// Reserve a displacement halo around spheres and an extended lower apron for wisps.
// Each lane marks one candidate block. Count rows first so compaction and
// hardware interpolation use the same atlas addresses on every run.
kernel void markPages(constant uint &n, device int *pages, device const float4 *points,
                      uint i [[thread_position_in_grid]]) {
    int3 p = pageAt(i) * brick - pageBias;
    pages[i] = 0;
    for (uint j = 0; j < n; ++j) {
        float4 s = points[j];
        float3 d = max(abs(float3(p) + 3.5f - s.xyz) - 3.5f, 0.f);
        if (length(d) <= s.w + 36 ||
            (p.y >= -104 && p.y <= 80 && length(d.xz) <= s.w + 80 && s.y - s.w < 116)) {
            pages[i] = 1;
            break;
        }
    }
}
// Rows run along Z. Y-major traversal puts the lower apron first.
inline uint rowStart(uint row) { return ((row % pagesX) * pagesY + row / pagesX) * pagesZ; }
kernel void countRows(constant uint &, device const int *pages, device uint *rows,
                      uint row [[thread_position_in_grid]]) {
    uint first = rowStart(row), n = 0;
    for (uint j = 0; j < pagesZ; ++j)
        n += pages[first + j];
    rows[row] = n;
}
kernel void scanRows(constant uint &size, device uint *rows, device uint *count,
                     uint i [[thread_position_in_grid]]) {
    uint total = 0;
    for (uint row = 0; row < size; ++row) {
        if (row == 27 * pagesX)
            count[0] = total; // y=-128 ... 87
        uint n = rows[row];
        rows[row] = total;
        total += n;
    }
    count[1] = total;
}
kernel void compactPages(constant uint &, device int *pages, device int4 *origins,
                         device const uint *rows, uint row [[thread_position_in_grid]]) {
    uint first = rowStart(row), id = rows[row];
    for (uint j = 0; j < pagesZ; ++j) {
        if (!pages[first + j])
            continue;
        origins[id] = int4(int3(row % pagesX, row / pagesX, j) * brick - pageBias, 0);
        pages[first + j] = ++id;
    }
}
// XYZR is in voxel units. Each group builds a short list for its 512 centers.
kernel void rasterCloud(constant uint &n, device const int4 *origins, device const float4 *points,
                        device float *fog, uint block [[threadgroup_position_in_grid]],
                        uint lane [[thread_index_in_threadgroup]]) {
    threadgroup uint ids[1024];
    threadgroup atomic_uint count;
    float values[2] = {0, 0};
    for (uint first = 0; first < n; first += 1024) {
        if (!lane)
            atomic_store_explicit(&count, 0, memory_order_relaxed);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint j = first + lane; j < min(n, first + 1024); j += 256) {
            float4 s = points[j];
            if (distance(float3(origins[block].xyz) + 3.5f, s.xyz) <= s.w + 6.1f)
                ids[atomic_fetch_add_explicit(&count, 1, memory_order_relaxed)] = j;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint total = atomic_load_explicit(&count, memory_order_relaxed);
        for (uint m = 0; m < 2; ++m) {
            float3 p = float3(voxelAt(block * CAHOKIA_LEAF_VOXEL_COUNT + lane + m * 256, origins));
            for (uint j = 0; j < total; ++j) {
                float4 s = points[ids[j]];
                values[m] = max(values[m], s.w - distance(p, s.xyz));
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    for (uint m = 0; m < 2; ++m)
        fog[block * CAHOKIA_LEAF_VOXEL_COUNT + lane + m * 256] = saturate(values[m] / 3);
}
kernel void clipBase(constant uint &, device const int4 *origins, device float *fog,
                     uint i [[thread_position_in_grid]]) {
    if (voxelAt(i, origins).y <= 8)
        fog[i] = 0;
}

// Reinitialize directly from subvoxel isocrossings. On coarse passes only
// even centers participate. Distances always travel in full-resolution voxels.
using Surface = nodecompute::SurfaceParams;
kernel void initializeDistance(constant Surface &cfg, device const int *pages,
                               device const int4 *origins, device const float *src,
                               device float *dst, uint i [[thread_position_in_grid]]) {
    int3 p = voxelAt(i, origins);
    if (cfg.step == 2 && any((p & 1) != 0))
        return;
    Field fog = {pages, src};
    float v = src[i] - cfg.iso, sum = 0;
    for (int a = 0; a < 3; ++a) {
        int3 h = 0;
        h[a] = cfg.step;
        float f = 0;
        for (int k = -1; k <= 1; k += 2) {
            float w = fog.get(p + h * k) - cfg.iso;
            if ((w < 0) != (v < 0))
                f = max(f, abs(w - v) / max(abs(v), 1.e-6f));
        }
        sum += f * f;
    }
    float d = sum > 0 ? float(cfg.step) * rsqrt(sum) : 48.f;
    dst[i] = v < 0 ? d : -d;
}
// Jacobi update of |grad d|=1 using the nearest upwind neighbor on each axis.
kernel void relaxDistance(constant Surface &cfg, device const int *pages,
                          device const int4 *origins, device const float *src, device float *dst,
                          uint i [[thread_position_in_grid]]) {
    int3 p = voxelAt(i, origins);
    if (cfg.step == 2 && any((p & 1) != 0))
        return;
    Field field = {pages, src};
    float h = cfg.step, v = src[i];
    float3 r;
    for (int j = 0; j < 3; ++j) {
        int3 e = 0;
        e[j] = cfg.step;
        r[j] = min(abs(field.get(p + e, 48)), abs(field.get(p - e, 48)));
    }
    float a = min(r.x, min(r.y, r.z)), c = max(r.x, max(r.y, r.z)), b = r.x + r.y + r.z - a - c;
    float t = a + h;
    if (t > b)
        t = (a + b + sqrt(max(0.f, 2 * h * h - (a - b) * (a - b)))) * .5f;
    if (t > c)
        t = (a + b + c +
             sqrt(
                 max(0.f, 3 * h * h - (a - b) * (a - b) - (a - c) * (a - c) - (b - c) * (b - c)))) /
            3;
    dst[i] = copysign(min(abs(v), t), v);
}
kernel void adjustProfile(constant uint &last, device float *fog, device const float *dist,
                          uint i [[thread_position_in_grid]]) {
    float t = last ? 20 : 10;
    if (fog[i] > 0 || dist[i] < 1)
        fog[i] = mix(.5f, last ? fog[i] : 1.f, saturate(2 * (dist[i] + t) / t));
}
kernel void sparseBillow(constant Params &cfg, device const int *pages, device const int4 *origins,
                         device const float *src, device const float *dist,
                         device const float *prior, device const Basis &basis,
                         device const FlowTable &flow, device float *dst, device float *memory,
                         uint tid [[thread_position_in_grid]]) {
    uint i = tid + cfg.firstLeaf * CAHOKIA_LEAF_VOXEL_COUNT;
    float3 p = float3(voxelAt(i, origins));
    int step = cfg.fine ? 1 : 2;
    Field sdf = {pages, dist}, fog = {pages, src}, history = {pages, prior};
    float d = sdf.interp(p, 48, step);
    float value = src[i], weight = 1;
    if (abs(d) <= cfg.reach * 20 + 3 || value > 0) {
        float3 normal;
        for (int j = 0; j < 3; ++j) {
            float3 h = 0;
            h[j] = step;
            normal[j] = sdf.interp(p + h, 48, step) - sdf.interp(p - h, 48, step);
        }
        float len = length(normal);
        if (len > 0) {
            normal /= len;
            float3 closest = p - normal * d;
            float prev = cfg.history.size.x ? history.interp(closest, 1) : 1;
            float amount = displaceNoise(closest * .05f, cfg, basis, flow) * prev;
            value = fog.interp(p - normal * (amount * cfg.preset.x / .05f));
            weight = (amount + prev) * .5f;
        }
    }
    dst[i] = value;
    if (cfg.history.size.y)
        memory[i] = weight;
}

// Scalar channel of Mountain.cpp. The two extra corners depend on the
// containing tetrahedron or octahedron of the stretched simplex lattice.
float scalar3(float3 p, device const Basis &b) {
    p *= 1.25f;
    float3 q = p - (p.x + p.y + p.z) * (1.f / 6);
    int3 cell = int3(floor(q));
    float3 f = q - float3(cell);
    float3 base = p - (float3(cell) + (cell.x + cell.y + cell.z) * (1.f / 3));
    int3 corners[10] = {int3(0),       int3(1, 0, 0), int3(0, 1, 0), int3(0, 0, 1), int3(1, 1, 0),
                        int3(1, 0, 1), int3(0, 1, 1), int3(1),       int3(0),       int3(0)};
    float height = f.x + f.y + f.z;
    int start = 1, end = 7;
    if (height <= 1 || height >= 2) {
        bool farSide = height >= 2;
        start = farSide ? 4 : 0;
        end = start + 4;
        if (farSide)
            f = 1 - f;
        int x = f.y > f.x ? 1 : 0;
        if (f.z > f[x])
            x = 2;
        int y = x == 0 ? 1 : 0, z = 3 - x - y;
        if (f[z] > f[y]) {
            int tmp = y;
            y = z;
            z = tmp;
        }
        int3 u = 0, v = 0;
        u[x] = 1;
        v[x] = 1;
        if ((farSide ? height - 2 : 1 - height) > f[y])
            u[y] = -1;
        else {
            u[y] = 1;
            v[y] = 1;
        }
        v[z] = -1;
        corners[8] = farSide ? 1 - u : u;
        corners[9] = farSide ? 1 - v : v;
    } else {
        float3 score = float3(f.y + f.z, f.x + f.z, f.x + f.y) - 1;
        int skip = abs(score.y) < abs(score.x) ? 1 : 0;
        if (abs(score.z) < abs(score[skip]))
            skip = 2;
        int x = (skip + 1) % 3, y = (skip + 2) % 3;
        bool a = score[x] > 0, c = score[y] > 0;
        int3 u = 1, v = 0;
        if (a == c) {
            if (a)
                v[skip] = 2;
            else
                u[skip] = -1;
        } else {
            u[a ? x : y] = -1;
            v[a ? y : x] = 2;
        }
        corners[8] = u;
        corners[9] = v;
    }
    float sum = 0;
    for (int j = start; j < end + 2; ++j) {
        int3 a = corners[j < end ? j : j - end + 8];
        float3 d = (base - float3(a)) - (a.x + a.y + a.z) * (1.f / 3);
        float t = 2 - dot(d, d);
        if (t <= 0)
            continue;
        int3 ix = (cell + a) & 8191;
        int k = b.perm[0][ix.x] ^ b.perm[1][ix.y] ^ b.perm[2][ix.z];
        t *= t;
        sum += t * t * dot(float3(b.gradients[k], b.gradients[k + 1], b.gradients[k + 2]), d);
    }
    return .5f + (10.f / 103) * sum;
}
float cutPlane(float2 xz, bool lower, device const Basis &b) {
    float scale = lower ? 3 : 5, rough = lower ? .55f : .6f;
    float3 p = float3(xz.x, lower ? 0.f : 1.f, xz.y) - (lower ? 0 : 75);
    float freq = 1 / scale, droop = lower ? 8 : 0, w = 1, sum = 0, result = 0, v = 1;
    for (int j = 0; j < 8; ++j) {
        float3 q = p * freq;
        q.x -= droop * v;
        v = 2 * scalar3(q, b) - .5f;
        result += w * v;
        sum += w;
        w *= rough;
        droop *= rough;
        freq *= 2.01234f;
    }
    v = result / sum;
    return lower ? saturate(1.5f - 2 * v) : 1 + 3 * pow(saturate(v), 2.2f);
}
kernel void makePlanes(constant uint &, device const Basis &b, device float2 *planes,
                       uint i [[thread_position_in_grid]]) {
    float2 p = float2(int2(i / 768, i % 768) - pageBias.xz) * .05f;
    planes[i] = float2(cutPlane(p, true, b), cutPlane(p, false, b));
}
inline int planeAt(int3 p) { return (p.x + 512) * 768 + p.z + 384; }
kernel void cutFloor(constant uint &, device const int4 *origins, device const float2 *planes,
                     device float *fog, uint i [[thread_position_in_grid]]) {
    int3 p = voxelAt(i, origins);
    if (p.y * .05f <= planes[planeAt(p)].x)
        fog[i] = 0;
}
// Split after measuring wind distance to the unbranched, floor-clipped cloud.
kernel void splitFog(constant uint &, device const int4 *origins, device const float2 *planes,
                     device const Basis &b, device float *body, device float *fog,
                     device float *raw, uint i [[thread_position_in_grid]]) {
    int3 p = voxelAt(i, origins);
    float mask = planes[planeAt(p)].y - p.y * .05f;
    raw[i] = mask < 0 ? 0 : body[i];
    fog[i] = 0;
    if (mask < 0 || body[i] == 0)
        return;
    float3 q = float3(p) * .025f;
    float avg = .497038f, pivot = avg * avg, total = 0, w = 1, energy = 1;
    for (int j = 0; j <= 8; ++j) {
        float v = saturate((scalar3(q, b) - .15302f) / (.850784f - .15302f));
        total += w * (abs(v - avg) / (1 - avg) - pivot);
        if (j)
            energy += 10 * w * w;
        w *= .5f;
        q *= 2.01234f;
    }
    float d = total / sqrt(energy), t = 2 * (d + pivot) - 1;
    float k = 2 - 6 * saturate(d * (1 - .1f * t * t) + pivot);
    fog[i] = mix(body[i], body[i] * k, saturate(mask));
    body[i] = 0;
}
kernel void sparseWind(constant uint &start, device const int4 *origins,
                       device const float2 *planes, device const FlowTable &table,
                       device const float *dist, device half4 *wind,
                       uint tid [[thread_position_in_grid]]) {
    uint i = tid + start;
    int3 p = voxelAt(i, origins);
    float mask = saturate(planes[planeAt(p)].y - p.y * .05f);
    float3 v = 0;
    if (mask > 0 && p.y >= -99) {
        float3 q = float3(p) * .025f;
        float w = 1;
        for (int j = 0; j <= 8; ++j) {
            v += w * flowNoise(q, table);
            w *= .5f;
            q *= 2;
        }
        v *= float3(25.f / 6, 8.75f / 6, 25.f / 6);
        v.x += .35f * saturate(dist[i] * .05f);
        v *= -20 * mask;
    }
    wind[i] = half4(half3(v), 0);
}
kernel void sparseTransport(constant uint &low, device const int *pages, device const int4 *origins,
                            device const half4 *wind, device const float *src, device float *dst,
                            uint i [[thread_position_in_grid]]) {
    int3 p = voxelAt(i, origins);
    float3 q = float3(p) + float3(wind[i].xyz);
    Field field = {pages, src};
    // Only pages below y=88 have transport storage.
    dst[i] = p.y < -99 || q.y >= 87 ? 0 : field.interp(q);
}
kernel void mergeFog(constant uint &, device float *body, device const float *fog,
                     uint i [[thread_position_in_grid]]) {
    body[i] = max(body[i], 2 * fog[i]);
}

// One thread scans eight adjacent outputs, sharing a running 40-sample window.
kernel void blurLines(constant uint &axis, device const int *pages, device const int4 *origins,
                      device const float *src, device float *dst,
                      uint i [[thread_position_in_grid]]) {
    int3 offset = 0, h = 0;
    h[axis] = 1;
    offset[(axis + 1) % 3] = (i / 8) % 8;
    offset[(axis + 2) % 3] = i % 8;
    int3 p = origins[i / 64].xyz + offset;
    Field field = {pages, src};
    float sum = 0;
    for (int j = -20; j < 20; ++j)
        sum += field.get(p + j * h);
    for (int k = 0; k < 8; ++k, p += h) {
        float delta = field.get(p + 20 * h) - field.get(p - 20 * h);
        dst[(i / 64) * CAHOKIA_LEAF_VOXEL_COUNT + localIndex(p)] = (sum + .5f * delta) / 40;
        sum += delta;
    }
}
kernel void sharpenCloud(constant uint &, device float *body, device const float *blur,
                         uint i [[thread_position_in_grid]]) {
    body[i] = max(0.f, 2 * body[i] - blur[i]);
}

// The extra positive face, edges and corner let the texture unit interpolate
// through block boundaries. Page zero always means vacuum.
inline uint3 atlasBase(uint id) {
    return uint3(id % tilesAcross, (id / tilesAcross) % tilesAcross, id / tilesPerLayer) * tile;
}
inline int3 tileOffset(uint k) { return int3(k / (tile * tile), (k / tile) % tile, k % tile); }
kernel void packAtlas(device const int *pages, device const int4 *origins, device const float *src,
                      texture3d<float, access::write> atlas, uint i [[thread_position_in_grid]]) {
    uint block = i / tileVolume, k = i % tileVolume;
    uint3 q = uint3(tileOffset(k));
    Field field = {pages, src};
    float v = field.get(origins[block].xyz + int3(q));
    atlas.write(float4(v), atlasBase(block) + q);
}
struct PreviewDensity {
    texture3d<float> atlas;
    device const int *pages;
    float4 sample(sampler s, float3 uv) const {
        float3 p = clamp(uv * float3(cropSize) - .5f, 0.f, float3(cropSize - 1)) +
                   float3(cropPage * brick);
        int3 b = int3(p) / brick;
        int id = pages[pageIndex(b)] - 1;
        if (id < 0)
            return 0;
        float3 texel = float3(atlasBase(id)) + (p - float3(b * brick)) + .5f;
        return atlas.sample(s, texel / float3(atlas.get_width(), atlas.get_height(), atlas.get_depth()));
    }
};

// Compact a read-only stage independently of the padded simulation topology.
// Include the positive faces here too, even when the 8^3 interior is empty.
inline float displayValue(Field f, int3 p, uint2 cfg) {
    int i = addressOf(f.pages, p);
    if (i < 0 || uint(i) >= cfg.x)
        return 0;
    float v = f.data[i];
    if (cfg.y == 1)
        return saturate(.5f - v); // wind distance in voxel units
    return max(0.f, cfg.y == 2 ? 2 * v : v);
}
kernel void visiblePages(constant uint2 &cfg, device const int *pages, device const int4 *origins,
                         device const float *src, device int *visible,
                         uint block [[threadgroup_position_in_grid]],
                         uint lane [[thread_index_in_threadgroup]]) {
    threadgroup atomic_uint occupied;
    if (!lane)
        atomic_store_explicit(&occupied, 0, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int3 p = origins[block].xyz;
    Field f = {pages, src};
    for (uint k = lane; k < tileVolume; k += 256) {
        if (displayValue(f, p + tileOffset(k), cfg) > 0) {
            atomic_store_explicit(&occupied, 1, memory_order_relaxed);
            break;
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (!lane)
        visible[pageIndex((p + pageBias) >> 3)] =
            atomic_load_explicit(&occupied, memory_order_relaxed);
}
kernel void snapshotAtlas(constant uint2 &cfg, device const int *pages, device const int4 *origins,
                          device const float *src, texture3d<float, access::write> atlas,
                          uint i [[thread_position_in_grid]]) {
    uint block = i / tileVolume;
    int3 q = tileOffset(i % tileVolume);
    Field f = {pages, src};
    float v = displayValue(f, origins[block].xyz + q, cfg);
    atlas.write(float4(v), atlasBase(block) + uint3(q));
}

// The path tracer again, reading this atlas.
#include "Lighting.metal"
