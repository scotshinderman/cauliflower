// Unbiased free flights in the trilinear density. One continuation and
// one shadow ray per path. Distances are in voxel units. The cloud
// has unit albedo. Guided continuations carry a phase/PDF correction.
#include "Volume.metal"
#include "Diffusion.metal"
#include "WideBounces.metal"

// Four decisions bound the accumulated importance weights on long paths.
// Choosing a continuation at order 16 first affects lighting at order 17.
inline uint guideSlot(uint order, uint sampling) {
    if (!(sampling & deepGuide))
        return order <= 4 ? order : 0;
    return order == 16 ? 1 : order == 24 ? 2 : order == 40 ? 3 : order == 72 ? 4 : 0;
}
inline uint mixSeed(uint x) {
    x = (x ^ (x >> 16)) * 0x7feb352du;
    x = (x ^ (x >> 15)) * 0x846ca68bu;
    return x ^ (x >> 16);
}
inline float uniform01(thread uint &state) {
    state = state * 747796405u + 2891336453u;
    uint v = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (float(((v >> 22u) ^ v) >> 9) + .5f) * (1.f / 8388608.f);
}
inline float3 scatterHG(float3 d, thread uint &rng) {
    constexpr float g = cloudG;
    float r = (1 - g * g) / (1 - g + 2 * g * uniform01(rng));
    float mu = clamp((1 + g * g - r * r) / (2 * g), -1.f, 1.f);
    float theta = 2 * M_PI_F * uniform01(rng);
    float3 u = normalize(cross(d, abs(d.y) < .9f ? float3(0, 1, 0) : float3(1, 0, 0)));
    return normalize(mu * d + sqrt(1 - mu * mu) * (cos(theta) * u + sin(theta) * cross(d, u)));
}
// A coarse directional histogram per 48-voxel cell. Each octant has
// three equal-area sectors, distinguished by the dominant axis.
inline uint spatialBin(float3 p, float3 d, float3 span) {
    uint3 cell = uint3(p) / guideWidth, dims = (uint3(span) + guideWidth - 1u) / guideWidth;
    uint index = (cell.z * dims.y + cell.y) * dims.x + cell.x;
    float3 a = abs(d);
    uint axis = a.x >= max(a.y, a.z) ? 0u : (a.y >= a.z ? 1u : 2u);
    uint octant = uint(d.x > 0) + 2u * uint(d.y > 0) + 4u * uint(d.z > 0);
    return guideBins * index + 3u * octant + axis;
}

// Resample two physical HG candidates using the learned return. Given
// both candidates, selecting i with probability p_i and weighting by
// 1/(2*p_i) preserves the mean of the two physical samples exactly.
inline float3 spatialScatter(thread Walk &w, float3 span, device const float *guide) {
    float3 a = scatterHG(w.d, w.rng);
    float3 b = scatterHG(w.d, w.rng);
    float x = guide[spatialBin(w.p, a, span)], y = guide[spatialBin(w.p, b, span)];
    float prob = clamp(x / (x + y), .35f, .65f);
    bool first = uniform01(w.rng) < prob;
    w.weight *= .5f / (first ? prob : 1 - prob);
    return first ? a : b;
}

// At early collisions, mix the physical HG lobe with an HG lobe about
// the sun. Probe the local sunward optical depth to avoid guiding inside
// opaque cores. These probes affect only the proposal, never the lighting.
inline float3 guidedScatter(Density density, constant TraceConfig &c, float3 sun, thread Walk &w) {
    float3 d = w.d;
    if (!(c.sampling & guideSun) || w.order > 5)
        return scatterHG(d, w.rng);
    float tau = 0;
    for (int j = 0; j < 4; ++j) {
        float3 uv = (w.p + (2 * j + 1) * sun) / c.span.xyz;
        if (any(uv < 0) || any(uv >= 1))
            break;
        tau += 2 * c.span.w * max(0.f, density.sample(uv));
    }
    float share = .06f * exp(-tau);
    if (share < .001f)
        return scatterHG(d, w.rng);
    float3 wi = scatterHG(uniform01(w.rng) < share ? sun : d, w.rng);
    float physical = phase(clamp(dot(d, wi), -1.f, 1.f), cloudG);
    float guide = phase(clamp(dot(sun, wi), -1.f, 1.f), cloudG);
    // Both proposals can generate wi. Use their full mixture density.
    w.weight *= physical / mix(physical, guide, share);
    return wi;
}
// Flight bounds, built in three steps for each 8^3 brick. A positive bound is the
// peak density in the brick and one sample around it, for interpolation. Such
// flights stop at the brick's faces. A negative bound is the clear distance in
// voxels along any axis, from anywhere in the brick.

// Longest search for density, in bricks.
constant constexpr int farthest = 32;

inline float peakDensity(texture3d<float, access::read> density, int3 lo, int3 hi) {
    float m = 0;
    for (int z = lo.z; z < hi.z; ++z)
        for (int y = lo.y; y < hi.y; ++y)
            for (int x = lo.x; x < hi.x; ++x)
                m = max(m, density.read(uint3(x, y, z)).x);
    return m;
}
inline int3 extent(texture3d<float, access::read> t) {
    return int3(t.get_width(), t.get_height(), t.get_depth());
}
struct Texels {
    int3 lo, hi;
};
// Where one brick is stored. Missing blocks are empty.
inline Texels brickTexels(texture3d<float, access::read> density, device const int *pages, int3 b) {
    if (sparseDensity) {
        int id = pages[pageIndex(b + cropPage)] - 1;
        int3 lo = id < 0 ? int3(0) : int3(atlasBase(id));
        return {lo, id < 0 ? lo : lo + brick};
    }
    int3 lo = b * brick;
    return {lo, min(lo + brick, extent(density))};
}
inline float brickPeak(texture3d<float, access::read> density, device const int *pages, int3 b) {
    Texels t = brickTexels(density, pages, b);
    return peakDensity(density, t.lo, t.hi);
}
kernel void brickPeaks(texture3d<float, access::read> density [[texture(0)]],
                       texture3d<float, access::write> peaks [[texture(1)]],
                       uint3 b [[thread_position_in_grid]]) {
    peaks.write(float4(brickPeak(density, nullptr, int3(b))), b);
}
kernel void sparseBrickPeaks(texture3d<float, access::read> atlas [[texture(0)]],
                             texture3d<float, access::write> peaks [[texture(1)]],
                             device const int *pages [[buffer(7)]],
                             uint3 b [[thread_position_in_grid]]) {
    peaks.write(float4(brickPeak(atlas, pages, int3(b))), b);
}
// Bricks to the nearest density, counting diagonal neighbors as one. Run once
// per axis. The first pass reads peaks and the others the previous distances.
kernel void brickDistance(texture3d<float, access::read> src [[texture(0)]],
                          texture3d<float, access::write> dst [[texture(1)]],
                          constant uint &axis [[buffer(0)]], uint3 b [[thread_position_in_grid]]) {
    int size = extent(src)[axis], best = farthest;
    for (int s = 0; s < best; ++s)
        for (int side = -1; side <= 1; side += 2) {
            int3 q = int3(b);
            q[axis] += side * s;
            if (q[axis] < 0 || q[axis] >= size)
                continue;
            float v = src.read(uint3(q)).x;
            int across = axis == 0 ? (v > 0 ? 0 : farthest) : int(v);
            best = min(best, max(s, across));
        }
    dst.write(float4(best), b);
}
inline float flightBound(texture3d<float, access::read> density, device const int *pages,
                         texture3d<float, access::read> peaks,
                         texture3d<float, access::read> bricksAway, uint3 b) {
    // Interpolation spreads density by up to one voxel.
    float away = bricksAway.read(b).x;
    if (away > 1)
        return 1 - brick * (away - 1);
    float m = peaks.read(b).x;
    for (int j = 0; j < 27; ++j) {
        int3 h = int3(j / 9, (j / 3) % 3, j % 3) - 1, q = int3(b) + h;
        if (any(q < 0) || any(q >= extent(peaks)) || peaks.read(uint3(q)).x <= m)
            continue;
        // The layer, edge or corner that touches this brick.
        Texels t = brickTexels(density, pages, q);
        int3 lo = select(t.lo, t.lo + brick - 1, h < 0);
        int3 hi = select(t.hi, t.lo + 1, h > 0);
        m = max(m, peakDensity(density, lo, hi));
    }
    return m;
}
kernel void brickMax(texture3d<float, access::read> density [[texture(0)]],
                     texture3d<float, access::read> peaks [[texture(1)]],
                     texture3d<float, access::read> bricksAway [[texture(2)]],
                     texture3d<float, access::write> major [[texture(3)]],
                     uint3 b [[thread_position_in_grid]]) {
    major.write(float4(flightBound(density, nullptr, peaks, bricksAway, b)), b);
}
kernel void sparseBrickMax(texture3d<float, access::read> atlas [[texture(0)]],
                           texture3d<float, access::read> peaks [[texture(1)]],
                           texture3d<float, access::read> bricksAway [[texture(2)]],
                           texture3d<float, access::write> major [[texture(3)]],
                           device const int *pages [[buffer(7)]],
                           uint3 b [[thread_position_in_grid]]) {
    major.write(float4(flightBound(atlas, pages, peaks, bricksAway, b)), b);
}
kernel void startWalk(device Walk *paths [[buffer(0)]], constant TraceConfig &c [[buffer(1)]],
                      uint i [[thread_position_in_grid]]) {
    Walk w = {};
    w.pixel = i;
    w.rng = mixSeed(i + c.first * c.width * c.height);
    float2 uv = (float2(i % c.width, (i / c.width) % c.height) +
                 float2(uniform01(w.rng), uniform01(w.rng))) /
                float2(c.width, c.height);
    float3 origin;
    if (c.viewer) {
        float2 plane =
            (float2(uv.x, 1 - uv.y) - .5f - float2(c.right.w, c.up.w)) * c.span.xy / c.zoom;
        origin = .5f * c.span.xyz + plane.x * c.right.xyz + plane.y * c.up.xyz +
                 length(c.span.xyz) * c.eye.xyz;
        w.d = -c.eye.xyz;
    } else {
        studioRay(uv, c.span.xyz * (c.span.w / 1.62f), origin, w.d);
        origin *= 1.62f / c.span.w;
    }
    float2 hit = interval(origin, w.d, c.span.xyz);
    w.p = hit.x < hit.y ? clamp(origin + hit.x * w.d, float3(0), c.span.xyz - .0001f) : origin;
    w.weight = 1;
    paths[i] = w;
}
inline bool outside(float3 p, float3 n) { return any(p < 0) || any(p >= n); }
// Only the first shadow ray contributes to the displayed image. Revisit
// the same vertex with a separate random stream for the conditional variance.
// The saved stream survives path compaction because pixel is the sample ID.
inline void finishVisibility(thread Walk &w, bool visible, constant TraceConfig &c,
                             device ShadowPair *pairs) {
    bool diagnostic = c.sampling == diagnoseShadows;
    bool replay = diagnostic && w.shadowHits != 0;
    if (visible && !replay) {
        w.sun += w.pending;
        if (w.order > 1)
            w.indirect += w.pending;
    }
    if (diagnostic) {
        device ShadowPair &pair = pairs[w.pixel];
        uint bin = w.order == 1 ? 0 : w.order <= 4 ? 1 : w.order <= 16 ? 2 : 3;
        if (visible) {
            if (replay)
                pair.replica[bin] += w.pending;
            else
                pair.primary[bin] += w.pending;
        }
        if (!replay && w.order == 1)
            pair.otherRng = mixSeed((w.pixel + c.first * c.width * c.height) ^ 0x80000000u);
        uint saved = w.rng;
        w.rng = pair.otherRng;
        pair.otherRng = saved;
        if (!replay) {
            w.shadowHits = 1;
            w.shadow = w.p;
            return;
        }
        w.shadowHits = 0;
    }
    w.pending = 0;
}
// Moves one path through up to c.iterations flights. Returns false once its light
// is in result. Only sparse density has a diffusion field.
inline bool advance(thread Walk &w, Density density, texture3d<float, access::read> major,
                    constant TraceConfig &c, device float4 *result, device GuideSample *records,
                    device const float *guide, device ShadowPair *pairs,
                    device const DiffuseCell *field) {
    float3 n = c.span.xyz;
    int3 bricks = extent(major);
    float3 sun = c.viewer ? normalize(c.sunDirection.xyz) : studioSun();
    float3 sky = float3(.03, .07, .23), E = float3(2.6, 2.5, 2.3);
    if (c.viewer) {
        sky = float3(0);
        float altitude = 1 - (float((w.pixel / c.width) % c.height) + .5f) / c.height;
        float air = .03f + .55f * (1 - altitude) * (1 - altitude);
        E = float3(2.69, 2.50, 1.93) * (1 - air) * c.sunColor.xyz;
    }
    for (uint k = 0; k < c.iterations; k++) {
        bool shadow = w.pending > 0;
        float3 p = shadow ? w.shadow : w.p;
        float3 d = shadow ? sun : w.d;
        if (outside(p, n)) {
            if (shadow) {
                finishVisibility(w, true, c, pairs);
                continue;
            }
            // Escape sees the constant environment or the diffuse ground disk.
            // Bounce off the disk and allow the new ray to re-enter the cloud.
            float scale = 4 / c.span.w;
            float3 center = .5f * n + float3(-103, -175.5, 24.5) * .416666667f * scale;
            float t = (center.y - 1000 * scale - p.y) / d.y;
            float3 disk = p + t * d;
            if (c.ground && d.y < 0 && t > 0 && length(disk.xz - center.xz) < 20000 * scale) {
                w.weight *= .2f;
                w.order++;
                w.shadowHits = 0;
                w.pending = w.weight * sun.y / M_PI_F;
                float2 s = interval(disk, sun, n);
                w.shadow = s.x < s.y ? clamp(disk + s.x * sun, float3(0), n - .0001f) : disk;
                float a = 2 * M_PI_F * uniform01(w.rng), r = uniform01(w.rng);
                w.d = float3(sqrt(r) * cos(a), sqrt(1 - r), sqrt(r) * sin(a));
                float2 h = interval(disk, w.d, n);
                w.p = h.x < h.y ? clamp(disk + h.x * w.d, float3(0), n - .0001f) : disk;
                continue;
            }
            result[w.pixel] = float4(w.sun * E + w.weight * sky, w.indirect);
            return false;
        }
        // After resolving the shadow, exclude all light already collected.
        // In training mode shadowHits is a one-step flag, also across compaction.
        if ((c.sampling & learnSpatial) && !shadow && w.shadowHits) {
            uint slot = w.pixel * guideSlots + w.shadowHits - 1u;
            records[slot] = GuideSample{1u + spatialBin(p, d, n), w.sun * E.x};
            w.shadowHits = 0;
        }
        // On a face, pick the brick ahead. Looking 1e-3 voxels ahead on each axis
        // also absorbs rounding, so every flight leaves its brick.
        int3 b = int3(floor((p + 1e-3f * sign(d)) / brick));
        float bound = any(b < 0) || any(b >= bricks) ? 0 : major.read(uint3(b)).x;
        float reach;
        if (bound < 0) {
            float3 a = abs(d);
            reach = -bound / max(a.x, max(a.y, a.z));
        } else {
            float3 face = (float3(b) + float3(d > 0)) * brick;
            float3 t = select(float3(1e9f), (face - p) / d, d != 0);
            reach = min(t.x, min(t.y, t.z));
        }
        float extinction = c.span.w * bound * (isWide(w.order) ? wideDensity : 1.f);
        float step = bound > 0 ? -log(uniform01(w.rng)) / extinction : 1e9f;
        p += min(step, reach) * d;
        bool accept = false;
        if (step < reach && !outside(p, n)) {
            float rho = density.sample(p / n);
            if (shadow && (c.sampling & ratioShadow) &&
                (!(c.sampling & shortShadow) || w.shadowHits < 2)) {
                // Ratio tracking accumulates fractional visibility instead of
                // returning a binary shadow sample. Short mode switches to ordinary
                // delta tracking after two candidates to bound extra cost.
                w.shadowHits++;
                w.pending *= 1 - saturate(rho / bound);
                // Roulette on tiny contributions preserves expected visibility.
                if (!(c.sampling & shortShadow) && w.pending > 0 && w.pending < .0001f)
                    w.pending = uniform01(w.rng) * .0001f < w.pending ? .0001f : 0;
            } else {
                accept = rho > uniform01(w.rng) * bound;
            }
        }
        if (shadow) {
            w.shadow = p;
            if (accept)
                finishVisibility(w, false, c, pairs);
        } else {
            w.p = p;
            if (accept) {
                // At this collision the field replaces both direct lighting
                // and the entire continuation. Previous shadows are resolved.
                if (sparseDensity && c.sampling == useDiffusion &&
                    w.order >= explicitBounces) {
                    float tail = diffuseTail(field, density.pages, p, d);
                    if (tail >= 0) {
                        float value = w.weight * tail;
                        result[w.pixel] = float4((w.sun + value) * E, w.indirect + value);
                        return false;
                    }
                }
                w.order++;
                w.shadow = p;
                w.shadowHits = 0;
                w.pending = w.weight * (isWide(w.order) ? widePhase : phase(dot(d, sun), cloudG));
                uint slot = guideSlot(w.order, c.sampling);
                if (c.sampling & learnSpatial)
                    w.shadowHits = slot;
                if ((c.sampling & useSpatial) && slot)
                    w.d = spatialScatter(w, n, guide);
                else if (isWide(w.order)) {
                    float u = uniform01(w.rng);
                    w.d = wideDirection(u, uniform01(w.rng));
                } else
                    w.d = guidedScatter(density, c, sun, w);
            }
        }
    }
    return true;
}
// Paths that are still going move to the front of the output. This limits
// divergence without cutting off deep paths or imposing Russian roulette on a
// conservative medium.
inline void keep(Walk w, device Walk *output, device atomic_uint *counter) {
    output[atomic_fetch_add_explicit(counter, 1u, memory_order_relaxed)] = w;
}
// The two kernels differ in where density comes from. Build this one with the
// sparseDensity constant off. Both also read the wideBounces constant.
kernel void advanceWalk(texture3d<float> voxels [[texture(0)]],
                        texture3d<float, access::read> major [[texture(1)]],
                        device const Walk *input [[buffer(0)]], device Walk *output [[buffer(1)]],
                        device atomic_uint *counter [[buffer(2)]],
                        device float4 *result [[buffer(3)]], constant TraceConfig &c [[buffer(4)]],
                        device GuideSample *records [[buffer(5)]],
                        device const float *guide [[buffer(6)]],
                        device ShadowPair *pairs [[buffer(8)]],
                        uint i [[thread_position_in_grid]]) {
    Walk w = input[i];
    Density density = {voxels, nullptr};
    if (advance(w, density, major, c, result, records, guide, pairs, nullptr))
        keep(w, output, counter);
}
// Build this one with sparseDensity on.
kernel void sparseAdvanceWalk(texture3d<float> atlas [[texture(0)]],
                              texture3d<float, access::read> major [[texture(1)]],
                              device const Walk *input [[buffer(0)]],
                              device Walk *output [[buffer(1)]],
                              device atomic_uint *counter [[buffer(2)]],
                              device float4 *result [[buffer(3)]],
                              constant TraceConfig &c [[buffer(4)]],
                              device GuideSample *records [[buffer(5)]],
                              device const float *guide [[buffer(6)]],
                              device const int *pages [[buffer(7)]],
                              device ShadowPair *pairs [[buffer(8)]],
                              device const DiffuseCell *field [[buffer(9)]],
                              uint i [[thread_position_in_grid]]) {
    Walk w = input[i];
    Density density = {atlas, pages};
    if (advance(w, density, major, c, result, records, guide, pairs, field))
        keep(w, output, counter);
}
