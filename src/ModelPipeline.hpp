#pragma once
#include <iostream>
#import "Compute.hpp"
#include "Volume.hpp"
#include "Motion.hpp"
#include <map>

struct Layout {
    simd_uint4 dims;
    simd_float4 origin;
};
using Buffer = id<MTLBuffer>;
using Texture = id<MTLTexture>;

// A dispatch binds Layout first, then each argument in kernel declaration
// order. Textures have their own Metal index space.
struct Pass {
    id<MTLComputeCommandEncoder> encoder;
    unsigned slot = 0;
    void bind(Buffer b) { [encoder setBuffer:b offset:0 atIndex:slot++]; }
    void bind(Texture t) { [encoder setTexture:t atIndex:0]; }
    template <class T> void bind(const T &v) {
        static_assert(std::is_trivially_copyable_v<T>);
        [encoder setBytes:&v length:sizeof(v) atIndex:slot++];
    }
};

struct ModelPipeline {
    Compute &gpu;
    Layout grid;
    size_t count;
    std::map<std::string, id<MTLComputePipelineState>> kernels;
    id<MTLCommandBuffer> cmd;
    Buffer field, shape, output, rim, dist, scratch, temp;
    Texture rest;

    Buffer allocate(size_t bytes) {
        auto b = [gpu.device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        if (!b)
            throw std::runtime_error("Metal cloud allocation failed");
        return b;
    }
    explicit ModelPipeline(Compute &device, bool animated)
        : gpu(device), grid{{480, animated ? 288u : 224u, 256, 0}, {-21, -5, -11, .1f}},
          count(size_t(grid.dims.x) * grid.dims.y * grid.dims.z) {
        field = allocate(count * 4);
        shape = allocate(count * 4);
        output = allocate(count * 4);
        auto desc = [[MTLTextureDescriptor alloc] init];
        desc.textureType = MTLTextureType3D;
        desc.pixelFormat = MTLPixelFormatRGBA16Float;
        desc.width = grid.dims.x / 4;
        desc.height = grid.dims.y / 4;
        desc.depth = grid.dims.z / 4;
        desc.storageMode = MTLStorageModePrivate;
        desc.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        rest = [gpu.device newTextureWithDescriptor:desc];
        if (!rest)
            throw std::runtime_error("rest field allocation failed");
    }

    template <typename... Args> void run(NSString *name, unsigned divisor, Args... args) {
        if (!cmd)
            cmd = [gpu.queue commandBuffer];
        auto &pipeline = kernels[name.UTF8String];
        if (!pipeline)
            pipeline = gpu.pipeline(name);
        Pass pass{[cmd computeCommandEncoder]};
        [pass.encoder setComputePipelineState:pipeline];
        pass.bind(grid);
        (pass.bind(args), ...);
        auto n = grid.dims / divisor;
        [pass.encoder dispatchThreads:MTLSizeMake(n.x, n.y, n.z)
                threadsPerThreadgroup:MTLSizeMake(8, 4, 4)];
        [pass.encoder endEncoding];
    }

    // Keep the original union intact across the entire wedge. Successive passes
    // ping-pong through two extra fields, leaving the last result in shape.
    void feedback(simd_float4 settings, bool moving, unsigned octaves = 4, unsigned detail = 6) {
        if (octaves < 1 || octaves > 6 || detail < 1 || detail > 6)
            throw std::runtime_error("Octaves must be between 1 and 6");
        if (!temp)
            temp = allocate(count * 4);
        Buffer previous = field;
        for (unsigned level = 0; level < octaves; ++level) {
            // Work backward from the destination for odd and even counts.
            Buffer next = ((octaves - level) % 2) ? shape : temp;
            run(@"displace", 1, previous, next, settings, level, unsigned(moving), detail, rest);
            previous = next;
        }
    }

    Buffer density(bool profile, unsigned wisps = 1) {
        if (!profile) {
            run(@"combine", 1, shape, output, wisps);
            return output;
        }
        if (!rim) {
            rim = allocate(count * 4);
            // Half precision at half resolution on each axis.
            dist = allocate(count / 4);
            scratch = allocate(count / 4);
        }
        run(@"rimProfile", 1, field, rim);
        run(@"pullRim", 1, field, rim, shape, output);
        run(@"rimDistance", 2, output, dist);
        for (int pair = 0; pair < 7; ++pair) {
            run(@"sweepRim", 2, dist, scratch);
            run(@"sweepRim", 2, scratch, dist);
        }
        run(@"innerProfile", 1, output, rim, dist);
        if (wisps)
            run(@"combine", 1, shape, rim, 2u);
        return rim;
    }

    Volume read(Buffer result) {
        Compute::finish(cmd);
        cmd = nil;
        auto n = grid.dims;
        auto o = grid.origin;
        float h = o.w;
        Volume v = {{n.x, n.y, n.z}, {o.x - .5f * h, o.y - .5f * h, o.z - .5f * h}, {h, h, h}, {}};
        auto values = static_cast<float *>(result.contents);
        v.density.assign(values, values + count);
        double mass = 0;
        for (float x : v.density) {
            if (!std::isfinite(x) || x < 0)
                throw std::runtime_error("invalid density");
            mass += x;
        }
        if (!mass)
            throw std::runtime_error("empty volume");
        std::cout << grid.dims.w << " particles, integrated density " << mass * .001 << "\n";
        return v;
    }
};
