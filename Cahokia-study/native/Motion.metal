#include <metal_stdlib>
using namespace metal;

// Position is in the original assembly frame. Two buoyant pulses have a rising
// core, radial outflow at the cap, and a slower descending ring around the edge.
// This prescribed velocity is for animation and does not solve fluid equations.
float3 pulse(float3 p, float3 center, float radius, float speed, float spread) {
    float3 q = (p - center) / radius;
    float r2 = dot(q.xz, q.xz);
    float y = q.y;
    float w = speed * exp(-r2 - .78f * y * y);
    float2 lateral = q.xz * w * (.87f * y + spread);
    return float3(lateral.x, w * (1 - .86f * r2), lateral.y);
}
float3 velocity(float3 p, float t) {
    float3 head = float3(-5 + 6 * t, 83 + 40 * t, -29 + 10 * t);
    float3 v = pulse(p, head, 49, 48, .29f);
    // Two unevenly timed sub-lobes keep the cap from rounding into a dome.
    float early = smoothstep(.0f, .34f, t);
    float late = smoothstep(.26f, .74f, t);
    v += pulse(p, head + float3(-17, 24 + 4 * t, 2), 19, early * 19, .35f);
    v += pulse(p, head + float3(21, 19, 10), 21, late * 25, .46f);
    v += pulse(p, head + float3(2, 11, 32), 18, late * 19, .32f);
    // Bias the crest toward the viewer.
    float3 q = (p - head) / 52;
    v += float3(5, -10 * q.z, 9 + 10 * q.y) * exp(-dot(q, q));
    // The shoulders lift briefly, then stall as the central cap passes them.
    float l = 1 - smoothstep(.08f, .49f, t);
    float3 a = (p - float3(-69, 75, -21)) / 42, b = (p - float3(71, 65, -38)) / 42;
    v += l * (float3(-6, 17, 3) * exp(-dot(a, a)) + float3(7, 11, 5) * exp(-dot(b, b)));
    // A delayed, shallower roll in the foreground. Keep the bottom anchored.
    float f = smoothstep(.06f, .52f, t);
    float3 front = float3(-14 + 8 * t, 33 + 18 * t, 76);
    v += pulse(p, front, 36, 31 * f, .28f);
    float3 u = (p - front) / 40;
    v += f * float3(8 * u.y, -8 * u.x, 7) * exp(-dot(u, u));
    return v * smoothstep(-45.f, 20.f, p.y);
}
// Store inverse displacement every four cells. Trace to the original density
// every frame so repeated resampling cannot erase the fine billows.
kernel void flow(texture3d<half, access::write> field [[texture(0)]],
                 constant float2 &params [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    float time = params.x;
    float3 start = float3(-192, -120, -173) + float3(id) * (params.y * 4);
    float3 p = start;
    float dt = time / 16;
    for (int i = 0; i < 16; i++) {
        float t = time - i * dt;
        float3 mid = p - .5f * dt * velocity(p, t);
        p -= dt * velocity(mid, t - .5f * dt);
    }
    field.write(half4(half3(p - start), 0), id);
}
// One skewed lattice of overlapping rounded caps. Every site keeps its position,
// onset and size for the whole shot. New sites start with zero displacement.
// The maximum support (.81) plus the jitter (.18) fits the 3x3 search.
float capLayer(float2 uv, float age, uint seed) {
    int2 cell = int2(floor(uv + .5f));
    float peak = 0;
    for (int y=-1; y<=1; ++y) {
        for (int x=-1; x<=1; ++x) {
            int2 site = cell + int2(x,y);
            uint h = uint(site.x)*73856093u ^ uint(site.y)*19349663u ^ seed;
            h = (h ^ (h >> 16))*0x7feb352du;
            h = (h ^ (h >> 15))*0x846ca68bu;
            h ^= h >> 16;
            float4 r = float4(uint4(h,h>>8,h>>16,h>>24) & 255u)/255.f;
            float2 offset = uv - float2(site) - .36f*(r.xy-.5f);
            float onset = .44f*r.z;
            float grow = smoothstep(onset,onset+.56f,age);
            float radius = (.65f+.16f*r.w)*(.58f+.42f*grow);
            float d2 = dot(offset,offset)/(radius*radius);
            float cap = saturate(1-d2);
            peak = max(peak, grow*(.72f+.28f*r.w)*cap*cap*(2-cap));
        }
    }
    return peak;
}

// A stereographic chart on the original upper/front shoulder. The extra
// displacement is along the rest ray. Each angular patch pushes out existing
// fog continuously, without inserting separate spheres or fading in opacity.
float3 growShoulder(float3 p, float t) {
    float3 q = p - float3(6.05,6.35,2.65);
    float radius = length(q);
    if (radius <= .35f || radius >= 6.2f) return p;
    float3 n = q/radius;
    float front = dot(n,float3(0,.8,.6));
    if (front <= -.17f) return p;
    float2 chart = 6.6f*float2(n.x, .6f*n.y-.8f*n.z)/(1+front);
    float gate = smoothstep(-.17f,.38f,front)*smoothstep(.35f,2.35f,radius)
        *(1-smoothstep(4.55f,6.2f,radius));
    float age = smoothstep(.04f,.94f,t);
    float primary = capLayer(chart/1.17f,age,999u);
    float2 rotated = float2(.8f*chart.x-.6f*chart.y,.6f*chart.x+.8f*chart.y);
    float child = capLayer(rotated/.59f,smoothstep(.18f,1.f,t),5123u);
    float fine = capLayer(chart/.29f,smoothstep(.3f,1.f,t),3217u);
    float displacement = .66f*primary + (.62f+.38f*primary)*(.36f*child+.16f*fine);
    return p - n*(gate*displacement);
}

kernel void warp(texture3d<float> rest [[texture(0)]], texture3d<half> field [[texture(1)]],
                 texture3d<float, access::write> target [[texture(2)]],
                 constant float2 &params [[buffer(0)]],
                 uint3 id [[thread_position_in_grid]]) {
    constexpr sampler interp(coord::pixel, address::clamp_to_edge, filter::linear);
    constexpr sampler vacuum(coord::pixel, address::clamp_to_zero, filter::linear);
    float3 p = float3(id) + .5f;
    float3 delta = float3(field.sample(interp, p * .25f + .5f).xyz);
    float growth = params.x, displacementScale = params.y;
    if (growth > 0) {
        // Convert the backtraced position to VDB coordinates before growth.
        float3 restP = (p + delta/.48f - float3(432.5,120.5,272.5))*.05f;
        delta += (growShoulder(restP,growth)-restP)*(.48f/.05f);
    }
    float d = 0;
    if (all(delta == 0.f)) {
        if (id.y < rest.get_height())
            d = rest.read(id).x;
    } else {
        d = rest.sample(vacuum, p + delta / displacementScale).x;
    }
    target.write(float4(d), id);
}

// Seed 999, in the native 0.05-unit VDB frame. Each guide carries a local
// dilation and angular velocity. The support follows its moving center so
// the crest can turn past the original silhouette. No time-varying noise.
float3 shoulderVelocity(float3 p, float t) {
    float3 pivot = float3(6.05, 6.95, 2.65);
    float3 rise = float3(1.55*t*t, 4.4*t-1.4*t*t, 1.05*t);
    float3 drift = float3(3.1*t, 4.4-2.8*t, 1.05);
    float3 q = p - pivot - rise;
    float radius = length(q / float3(6.6, 6.4, 6.3));
    float w = 1-smoothstep(.42f, 1.1f, radius);
    // Rightward and toward camera at the top. Keep the underside attached.
    float3 omega = float3(.36, -.08, -.64) * (.55f+.9f*t);
    float3 v = w * (drift + cross(omega, q) + (.39f-.16f*t)*q);
    // Mountain rows 354, 352 and 332. Turn the offsets along with the carrier.
    const float3 buds[] = {float3(4.649,7.859,2.234), float3(8.338,7.704,3.143),
                           float3(5.995,6.864,4.539)};
    for (int j=0; j<3; ++j) {
        float3 offset = buds[j] - pivot;
        float angle = -.64f*(.55f*t+.45f*t*t);
        float2 a = offset.xy;
        offset.xy = cos(angle)*a + sin(angle)*float2(-a.y,a.x);
        float3 r = q - offset*(1+.32f*t);
        float pulse = max(0.f, 1.f-abs(t-(.23f+.27f*j))/.36f);
        float local = 1-smoothstep(.65f, 3.15f, length(r));
        float3 axis = j==0 ? float3(.32,0,.56) : float3(.55,0,-.64);
        v += local*pulse*(.68f*r + cross(axis,r) + float3(.18,1.65,.5));
    }
    // Row 152 lifts a fraction of a unit then stalls.
    float3 left = p - float3(-2.379,6.93,3.395);
    v.y += 1.6f*(1-smoothstep(.04f,.31f,t))*(1-smoothstep(1.f,4.4f,length(left)));
    return v*smoothstep(1.f,5.f,p.y);
}
kernel void shoulderFlow(texture3d<half, access::write> field [[texture(0)]],
                         constant float2 &params [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    float3 start = (float3(id)*4 - float3(432.5,120.5,272.5))*.05f;
    float3 p=start;
    float time=smoothstep(0.f,1.f,params.x);
    float dt=time/24;
    if (p.x > -7 && p.y > 1 && abs(p.z-3)<9) {
        for(int i=0; i<24; ++i) {
            float t=time-i*dt;
            float3 mid=p-.5f*dt*shoulderVelocity(p,t);
            p-=dt*shoulderVelocity(mid,t-.5f*dt);
        }
    }
    // warp expects a world-space displacement in the preview grid's units.
    field.write(half4(half3((p-start)*(params.y/.05f)),0), id);
}
