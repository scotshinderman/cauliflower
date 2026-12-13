#pragma once
#include <array>
#include "Compute.hpp"
#include <simd/simd.h>
#include <stdexcept>

// Scratch is retained for a run and never shared by two sims at once.
struct Tall {
    using Buffer = id<MTLBuffer>;
    using Pipe = id<MTLComputePipelineState>;
    Compute gpu { @TALL_SHADER };
    Pipe x = gpu.pipeline(@"transformX"), y = gpu.pipeline(@"transformY"),
         solve = gpu.pipeline(@"column"), back = gpu.pipeline(@"backX"),
         correct = gpu.pipeline(@"subtractGradient"), check = gpu.pipeline(@"checkFlow");
    Buffer spec, coeff, p, result;
    unsigned z, cells;
    float speed = 0;
    Tall(unsigned height) : z(height), cells(65536 * z) {
        if (check.threadExecutionWidth != 32)
            throw std::runtime_error("expected 32-wide SIMD groups");
        auto alloc = [&](size_t bytes) {
            auto b = [gpu.device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
            if (!b)
                throw std::runtime_error("projection allocation");
            return b;
        };
        spec = alloc(8 * 33024 * z);
        coeff = alloc(4 * 33024 * z);
        p = alloc(4 * cells);
        result = alloc(16 * (cells / 32));
    }
    float project(std::array<Buffer, 3> faces) {
        auto [u, v, w] = faces;
        for (int iter = 0; iter < 3; ++iter) {
            auto cmd = [gpu.queue commandBuffer];
            auto enc = [cmd computeCommandEncoder];
            auto run = [&](Pipe pipe, unsigned groups, std::initializer_list<Buffer> buffers,
                           int parameter = 0) {
                [enc setComputePipelineState:pipe];
                unsigned j = 0;
                for (auto b : buffers)
                    [enc setBuffer:b offset:0 atIndex:j++];
                if (parameter)
                    [enc setBytes:&parameter length:4 atIndex:j];
                [enc dispatchThreadgroups:MTLSizeMake(groups, 1, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            };
            run(x, 256 * z, {u, v, w, spec});
            run(y, 129 * z, {spec}, -1);
            run(solve, 258, {spec, coeff}, z);
            run(y, 129 * z, {spec}, 1);
            run(back, 256 * z, {spec, p});
            run(correct, cells / 128, {u, v, w, p});
            run(check, cells / 128, {u, v, w, result});
            [enc endEncoding];
            Compute::finish(cmd);
            simd_float4 maxV = {};
            auto m = (const simd_float4 *)result.contents;
            for (unsigned i = 0; i < cells / 32; ++i)
                maxV = simd_max(m[i], maxV);
            speed = maxV.x + maxV.y + maxV.z;
            if (maxV.w <= 1.e-5f)
                return maxV.w;
        }
        throw std::runtime_error("divergence above tolerance");
    }
};
