#include <metal_stdlib>
using namespace metal;
kernel void coordinates(constant uint4 &layout [[buffer(0)]],
                        constant float4 &spacing [[buffer(1)]],
                        device float4 *output [[buffer(2)]],
                        uint3 id [[thread_position_in_grid]]) {
    uint3 n = layout.xyz;
    if (any(id >= n)) return;
    float3 offset(0.5f);
    if (layout.w < 3) offset[layout.w] = 0;
    uint index = id.x + n.x * (id.y + n.y * id.z);
    output[index] = float4((float3(id) + offset) * spacing.xyz, 1);
}
