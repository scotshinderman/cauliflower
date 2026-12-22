// Unbiased free flights in the trilinear density. One continuation and
// one shadow ray per path. Distances are in voxel units. The WDAS cloud
// has unit albedo. Guided continuations carry a phase/PDF correction.
#ifndef CAHOKIA_SPARSE
typedef texture3d<float> PreviewDensity;
#endif
using namespace lighting;
// Four decisions bound the accumulated importance weights on long paths.
// Choosing a continuation at order 16 first affects lighting at order 17.
uint guideSlot(uint order, uint sampling) {
    if (!(sampling & deepGuide))
        return order <= 4 ? order : 0;
    return order == 16 ? 1 : order == 24 ? 2 : order == 40 ? 3 : order == 72 ? 4 : 0;
}
uint mixSeed(uint x) {
    x = (x ^ (x >> 16)) * 0x7feb352du;
    x = (x ^ (x >> 15)) * 0x846ca68bu;
    return x ^ (x >> 16);
}
float uniform01(thread uint &state) {
    state = state * 747796405u + 2891336453u;
    uint v = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (float(((v >> 22u) ^ v) >> 9) + .5f) * (1.f / 8388608.f);
}
float3 scatterHG(float3 d, thread uint &rng) {
    constexpr float g = cloudG;
    float r = (1 - g * g) / (1 - g + 2 * g * uniform01(rng));
    float mu = clamp((1 + g * g - r * r) / (2 * g), -1.f, 1.f);
    float theta = 2 * M_PI_F * uniform01(rng);
    float3 u = normalize(cross(d, abs(d.y) < .9f ? float3(0, 1, 0) : float3(1, 0, 0)));
    return normalize(mu * d + sqrt(1 - mu * mu) * (cos(theta) * u + sin(theta) * cross(d, u)));
}
// A coarse directional histogram per 48-voxel cell. Each octant has
// three equal-area sectors, distinguished by the dominant axis.
uint spatialBin(float3 p, float3 d, float3 span) {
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
float3 spatialScatter(thread Walk &w, float3 span, device const float *guide) {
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
float3 guidedScatter(PreviewDensity density, constant TraceConfig &c, float3 sun, thread Walk &w) {
    float3 d = w.d;
    if (!(c.sampling & guideSun) || w.order > 5)
        return scatterHG(d, w.rng);
    float tau = 0;
    for (int j = 0; j < 4; ++j) {
        float3 uv = (w.p + (2 * j + 1) * sun) / c.span.xyz;
        if (any(uv < 0) || any(uv >= 1))
            break;
        tau += 2 * c.span.w * max(0.f, density.sample(linearVolume, uv).x);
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
// Each 8^3 brick includes the neighboring bricks and one sample of
// interpolation support. Its bound holds for a flight of up to 8 voxels.
#ifdef CAHOKIA_SPARSE
#include "Diffusion.metal"
#define CAHOKIA_BRICK_MAX sparseBrickMax
#define CAHOKIA_START_WALK sparseStartWalk
#define CAHOKIA_ADVANCE_WALK sparseAdvanceWalk
// The camera crop starts on block boundaries. Reduce the 512 true samples
// per brick, then cover the dense tracer's [-9,+16] support conservatively.
kernel void blockPeaks(texture3d<float, access::read> atlas [[texture(0)]],
                       texture3d<float, access::write> peaks [[texture(1)]],
                       device const int *pages [[buffer(7)]], uint3 b [[thread_position_in_grid]]) {
    int id = pages[pageIndex(int3(b) + cropPage)] - 1;
    float m = 0;
    if (id >= 0) {
        uint3 base = atlasBase(id);
        for (uint j = 0; j < CAHOKIA_LEAF_VOXEL_COUNT; ++j)
            m = max(
                m, atlas.read(base + uint3(j / (brick * brick), (j / brick) % brick, j % brick)).x);
    }
    peaks.write(float4(m), b);
}
kernel void CAHOKIA_BRICK_MAX(texture3d<float, access::read> peaks [[texture(0)]],
                              texture3d<float, access::write> major [[texture(1)]],
                              uint3 b [[thread_position_in_grid]]) {
    int3 lo = max(int3(b) - 2, 0),
         hi = min(int3(b) + 3, int3(peaks.get_width(), peaks.get_height(), peaks.get_depth()));
    float m = 0;
    for (int z = lo.z; z < hi.z; ++z)
        for (int y = lo.y; y < hi.y; ++y)
            for (int x = lo.x; x < hi.x; ++x)
                m = max(m, peaks.read(uint3(x, y, z)).x);
    major.write(float4(m), b);
}
#else
#define CAHOKIA_BRICK_MAX brickMax
#define CAHOKIA_START_WALK startWalk
#define CAHOKIA_ADVANCE_WALK advanceWalk
kernel void CAHOKIA_BRICK_MAX(texture3d<float, access::read> density [[texture(0)]],
                              texture3d<float, access::write> major [[texture(1)]],
                              uint3 b [[thread_position_in_grid]]) {
    int3 n = int3(density.get_width(), density.get_height(), density.get_depth());
    float m = 0;
    int3 lo = max(int3(b) * brick - (brick + 1), 0), hi = min(int3(b) * brick + (2 * brick + 1), n);
    for (int z = lo.z; z < hi.z; z++)
        for (int y = lo.y; y < hi.y; y++)
            for (int x = lo.x; x < hi.x; x++)
                m = max(m, density.read(uint3(x, y, z)).x);
    major.write(float4(m), b);
}
#endif
kernel void CAHOKIA_START_WALK(device Walk *paths [[buffer(0)]],
                               constant TraceConfig &c [[buffer(1)]],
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
bool outside(float3 p, float3 n) { return any(p < 0) || any(p >= n); }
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
kernel void CAHOKIA_ADVANCE_WALK(
#ifdef CAHOKIA_SPARSE
    texture3d<float> atlas [[texture(0)]], device const int *pages [[buffer(7)]],
    device const DiffuseCell *field [[buffer(9)]],
#else
    texture3d<float> density [[texture(0)]],
#endif
    texture3d<float, access::read> major [[texture(1)]], device const Walk *input [[buffer(0)]],
    device Walk *output [[buffer(1)]], device atomic_uint *counter [[buffer(2)]],
    device float4 *result [[buffer(3)]], constant TraceConfig &c [[buffer(4)]],
    device GuideSample *records [[buffer(5)]], device const float *guide [[buffer(6)]],
    device ShadowPair *pairs [[buffer(8)]], uint i [[thread_position_in_grid]]) {
#ifdef CAHOKIA_SPARSE
    PreviewDensity density = {atlas, pages};
#endif
    Walk w = input[i];
    float3 n = c.span.xyz;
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
            // Escape sees the constant environment or the diffuse WDAS disk.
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
            return;
        }
        // After resolving the shadow, exclude all light already collected.
        // In training mode shadowHits is a one-step flag, also across compaction.
        if ((c.sampling & learnSpatial) && !shadow && w.shadowHits) {
            uint slot = w.pixel * guideSlots + w.shadowHits - 1u;
            records[slot] = GuideSample{1u + spatialBin(p, d, n), w.sun * E.x};
            w.shadowHits = 0;
        }
        float bound = major.read(uint3(p) / brick).x;
        float step = bound > 0 ? -log(uniform01(w.rng)) / (c.span.w * bound) : float(brick + 1);
        p += min(step, float(brick)) * d;
        bool accept = false;
        if (step < brick && !outside(p, n)) {
            float rho = density.sample(linearVolume, p / n).x;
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
#ifdef CAHOKIA_SPARSE
                // At this collision the field replaces both direct lighting
                // and the entire continuation. Previous shadows are resolved.
                if (c.sampling == useDiffusion && w.order >= explicitBounces) {
                    float tail = diffuseTail(field, pages, p, d);
                    if (tail >= 0) {
                        float value = w.weight * tail;
                        result[w.pixel] = float4((w.sun + value) * E, w.indirect + value);
                        return;
                    }
                }
#endif
                w.order++;
                w.shadow = p;
                w.shadowHits = 0;
                w.pending = w.weight * phase(dot(d, sun), cloudG);
                uint slot = guideSlot(w.order, c.sampling);
                if (c.sampling & learnSpatial)
                    w.shadowHits = slot;
                if ((c.sampling & useSpatial) && slot)
                    w.d = spatialScatter(w, n, guide);
                else
                    w.d = guidedScatter(density, c, sun, w);
            }
        }
    }
    // Compaction limits divergence without cutting off deep paths or
    // imposing Russian roulette on a conservative medium.
    output[atomic_fetch_add_explicit(counter, 1u, memory_order_relaxed)] = w;
}
