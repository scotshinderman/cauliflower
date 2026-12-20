// Unbiased free flights in the trilinear density. One continuation and
// one shadow ray per path. Distances are in voxel units. The WDAS cloud
// has unit albedo, so HG sampling cancels the phase/pdf at continuation.
struct TraceConfig {
    float4 span; // grid dimensions, extinction per voxel
    uint width, height, first, count;
    uint iterations, single, ground, unused;
};
struct Walk {
    float3 p, d, shadow;
    float sun, pending, weight;
    uint rng, pixel, order;
    float indirect;
};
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
    constexpr float g = .877f;
    float r = (1 - g * g) / (1 - g + 2 * g * uniform01(rng));
    float mu = clamp((1 + g * g - r * r) / (2 * g), -1.f, 1.f);
    float theta = 2 * M_PI_F * uniform01(rng);
    float3 u = normalize(cross(d, abs(d.y) < .9f ? float3(0, 1, 0) : float3(1, 0, 0)));
    return normalize(mu * d + sqrt(1 - mu * mu) * (cos(theta) * u + sin(theta) * cross(d, u)));
}
// Each 8^3 brick includes the neighboring bricks and one sample of
// interpolation support. Its bound holds for a flight of up to 8 voxels.
kernel void brickMax(texture3d<float, access::read> density [[texture(0)]],
                     texture3d<float, access::write> major [[texture(1)]],
                     uint3 b [[thread_position_in_grid]]) {
    int3 n = int3(density.get_width(), density.get_height(), density.get_depth());
    float m = 0;
    int3 lo = max(int3(b) * 8 - 9, 0), hi = min(int3(b) * 8 + 17, n);
    for (int z = lo.z; z < hi.z; z++)
        for (int y = lo.y; y < hi.y; y++)
            for (int x = lo.x; x < hi.x; x++)
                m = max(m, density.read(uint3(x, y, z)).x);
    major.write(float4(m), b);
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
    studioRay(uv, c.span.xyz * (c.span.w / 1.62f), origin, w.d);
    origin *= 1.62f / c.span.w;
    float2 hit = interval(origin, w.d, c.span.xyz);
    w.p = hit.x < hit.y ? clamp(origin + hit.x * w.d, float3(0), c.span.xyz - .0001f) : origin;
    w.weight = 1;
    paths[i] = w;
}
bool outside(float3 p, float3 n) { return any(p < 0) || any(p >= n); }
kernel void advanceWalk(texture3d<float> density [[texture(0)]],
                        texture3d<float, access::read> major [[texture(1)]],
                        device const Walk *input [[buffer(0)]], device Walk *output [[buffer(1)]],
                        device atomic_uint *counter [[buffer(2)]],
                        device float4 *result [[buffer(3)]], constant TraceConfig &c [[buffer(4)]],
                        uint i [[thread_position_in_grid]]) {
    Walk w = input[i];
    float3 n = c.span.xyz;
    float3 sun = studioSun();
    float3 sky = float3(.03, .07, .23), E = float3(2.6, 2.5, 2.3);
    for (uint k = 0; k < c.iterations; k++) {
        bool shadow = w.pending > 0;
        float3 p = shadow ? w.shadow : w.p;
        float3 d = shadow ? sun : w.d;
        if (outside(p, n)) {
            if (shadow) {
                w.sun += w.pending;
                if (w.order > 1)
                    w.indirect += w.pending;
                w.pending = 0;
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
        float bound = major.read(uint3(p) / 8).x;
        float step = bound > 0 ? -log(uniform01(w.rng)) / (c.span.w * bound) : 9.f;
        p += min(step, 8.f) * d;
        bool accept = false;
        if (step < 8 && !outside(p, n)) {
            float rho = density.sample(linearVolume, p / n).x;
            accept = rho > uniform01(w.rng) * bound;
        }
        if (shadow) {
            w.shadow = p;
            if (accept)
                w.pending = 0;
        } else {
            w.p = p;
            if (accept) {
                w.order++;
                w.shadow = p;
                w.pending = w.weight * phase(dot(d, sun), .877f);
                w.d = scatterHG(d, w.rng);
            }
        }
    }
    // Compaction limits divergence without cutting off deep paths or
    // imposing Russian roulette on a conservative medium.
    output[atomic_fetch_add_explicit(counter, 1u, memory_order_relaxed)] = w;
}
