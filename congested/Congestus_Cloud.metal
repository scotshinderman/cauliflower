#include <metal_stdlib>
#include "shaderParams.h"
using namespace metal;


constant float3x3 ROT = float3x3(
    float3(0.0f, 0.8f, 0.6f),
    float3(-0.8f, 0.36f, -0.48f),
    float3(-0.6f, -0.48f, 0.64f));

uint3 pcg3(uint3 x) {
    uint3 v = x * 1664525u + 1013904223u;
    v.x += v.y * v.z;
    v.y += v.z * v.x;
    v.z += v.x * v.y;
    v ^= v >> uint3(16u);
    v.x += v.y * v.z;
    v.y += v.z * v.x;
    v.z += v.x * v.y;
    return v;
}

// F1 cellular distance, in cell units.
float worley(float3 p) {
    float3 ip = floor(p);
    float3 fp = p - ip;
    int3 ii = int3(ip);
    float m = 8.0f;

    for (int k = -1; k <= 1; k++) {
        for (int j = -1; j <= 1; j++) {
            for (int i = -1; i <= 1; i++) {
                int3 cell = ii + int3(i, j, k);
                float3 o = float3(pcg3(uint3(cell))) * 2.3283064e-10f;
                float3 r = float3(i, j, k) + o - fp;
                m = min(m, dot(r, r));
            }
        }
    }
    return sqrt(m);
}

// Signed-distance-like field: sphere + hierarchical hemispherical bumps.
float sdf(float3 p, int oct, constant CloudUniforms& u) {
    float d = length(p) - 0.85f;
    float3 q = p * 1.6f;
    float a = u.bump;
    const float r = 0.72f;

    for (int i = 0; i < oct; i++) {
        float w = worley(q);
        float dome = sqrt(max(r * r - w * w, 0.0f)) / r;
        d -= a * (dome - 0.45f);
        q = ROT * q * 2.3f + float3(1.7f, 9.2f, 3.1f);
        a *= 0.42f;
    }
    return max(d, -p.y - 0.6f);
}

float sigma(float3 p, int oct, constant CloudUniforms& u) {
    
    float v = -sdf(p, oct, u) * 10.0f;    
    v = worley(p);
    v = clamp(v, 0., 1.);
    return u.dens * smoothstep(0.0f, 1.0f,v);
}

float tauAlong(float3 p, float3 dir, int oct, constant CloudUniforms& u) {
    float tau = 0.0f;
    float t = 0.0f;
    float h = 0.06f;

    for (int i = 0; i < 5; i++) {
        t += h * 0.5f;
        tau += sigma(p + dir * t, oct, u) * h;
        t += h * 0.5f;
        h *= 1.7f;
    }
    return tau;
}

float hg(float c, float g) {
    float g2 = g * g;
    return (1.0f - g2) /
           pow(1.0f + g2 - 2.0f * g * c, 1.5f);
}

float3 skyCol(float3 rd, float3 sun) {
    float h = clamp(rd.y, 0.0f, 1.0f);
    float3 c = mix(
        float3(0.85f, 0.92f, 1.0f) * 0.9f,
        float3(0.18f, 0.42f, 0.95f) * 0.85f,
        pow(h, 0.55f));
    c += float3(1.0f, 0.85f, 0.6f) *
         pow(max(dot(rd, sun), 0.0f), 48.0f) * 0.35f;
    return c;
}

kernel void congestus(
    texture2d<float, access::write> outTexture [[texture(0)]],
    constant CloudUniforms& u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= uint(u.res.x) || gid.y >= uint(u.res.y)) {
        return;
    }

    float2 fc = float2(gid) + 0.5f;
    float2 uv = (float2(fc.x, u.res.y - fc.y) * 2.0f - u.res) / u.res.y;

    float yaw = u.cam.x;
    float pitch = u.cam.y;
    float dist = u.cam.z;
    float3 ro = dist *
        float3(cos(pitch) * sin(yaw),
               sin(pitch),
               cos(pitch) * cos(yaw));

    float3 fw = normalize(-ro);
    float3 rt = normalize(cross(fw, float3(0.0f, 1.0f, 0.0f)));
    float3 up = cross(rt, fw);
    float3 rd = normalize(uv.x * rt + uv.y * up + 1.7f * fw);

    float3 sun = normalize(u.sun.xyz);
    int oct = int(u.sun.w);
    float3 bg = skyCol(rd, sun);

    const float R = 1.3f;
    float b = dot(ro, rd);
    float hh = b * b - (dot(ro, ro) - R * R);
    float3 col = float3(0.0f);
    float T = 1.0f;

    if (hh > 0.0f) {
        float sq = sqrt(hh);
        float t = max(-b - sq, 0.0f);
        float t1 = -b + sq;
        float jit = fract(
            52.9829189f *
            fract(dot(fc, float2(0.06711056f, 0.00583715f))));
        t += jit * 0.03f;
        float cosT = dot(rd, sun);

        for (int n = 0; n < 220; n++) {
            if (t > t1 || T < 0.01f) {
                break;
            }

            float3 p = ro + rd * t;
            float d = sdf(p, oct, u);
            if (d > 0.06f) {
                t += clamp(d * 0.4f, 0.03f, 0.15f);
                continue;
            }

            const float dt = 0.03f;
            float sg = smoothstep(
                           0.0f, 1.0f,
                           clamp(-d * 10.0f, 0.0f, 1.0f)) * u.dens;
            if (sg > 0.02f) {
                float tau = tauAlong(p, sun, 3, u);
                float Ls = 0.0f;
                float a = 1.0f;
                float bb = 1.0f;
                float c = 1.0f;

                for (int k = 0; k < 4; k++) {
                    float ph = mix(
                        hg(cosT, 0.65f * c),
                        hg(cosT, -0.25f * c),
                        0.25f);
                    Ls += a * ph * exp(-tau * bb);
                    a *= 0.5f;
                    bb *= 0.5f;
                    c *= 0.5f;
                }

                float tu = tauAlong(
                    p, float3(0.0f, 1.0f, 0.0f), 2, u);
                float3 amb =
                    float3(0.35f, 0.5f, 0.8f) * 0.9f *
                        exp(-tu * 0.35f) +
                    float3(0.35f, 0.3f, 0.25f) * 0.15f;
                float3 S = float3(1.0f, 0.96f, 0.88f) * 2.0f * Ls + amb;
                float ex = exp(-sg * dt);
                col += T * S * (1.0f - ex);
                T *= ex;
            }
            t += dt;
        }
    }

    float3 o = col + bg * T;
    o = 1.0f - exp(-o * 1.1f);
    o = pow(o, float3(1.0f / 2.2f));
    outTexture.write(float4(o, 1.0f), gid);
}
