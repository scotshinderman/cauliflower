#include "NodeCompute.hpp"
#include "Hero.hpp"
#include "NodeSource.hpp"
#include "BillowyNoise.hpp"
#include <openvdb/tools/Dense.h>
#include <openvdb/tree/LeafManager.h>
#import <Metal/Metal.h>
#include <cstring>
#include <stdexcept>

namespace nodegpu {
namespace {
using Buf = id<MTLBuffer>;
using Pipeline = id<MTLComputePipelineState>;
using Dense = openvdb::tools::Dense<float>;
using Bounds = openvdb::CoordBBox;
struct Box { simd_int4 lo, size; };
struct Params {
    Box density, sdf, history;
    simd_float4 preset;
    float dx, reach;
    unsigned fine, firstLeaf;
};
static_assert(sizeof(Params) == 128);
static_assert(sizeof(billowy::Flow) == 3*8192*2 + 8192*9*4);
static_assert(sizeof(billowy::XNoise4) == 4*8192*4 + 8200*4);
simd_int4 xyz(openvdb::Coord c) { return {c.x(),c.y(),c.z(),0}; }
Box bounds(Bounds b) { return {xyz(b.min()),xyz(b.dim())}; }

struct Device {
    id<MTLDevice> gpu = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [gpu newCommandQueue];
    id<MTLLibrary> lib;
    Device() {
        if (!queue) throw std::runtime_error("No Metal compute device");
        NSError *error = nil;
        auto options = [MTLCompileOptions new];
        // Derivatives feed the next octave. Avoid reassociation of the lattice math.
        options.fastMathEnabled = NO;
        lib = [gpu newLibraryWithSource:[NSString stringWithUTF8String:nodeShader]
                               options:options error:&error];
        if (!lib) throw std::runtime_error(error.localizedDescription.UTF8String);
    }
    Pipeline pipeline(NSString *name) {
        NSError *error = nil;
        auto p = [gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:name] error:&error];
        if (!p) throw std::runtime_error(error.localizedDescription.UTF8String);
        return p;
    }
    Buf buffer(size_t bytes, const void *src = nullptr) {
        if (!bytes || bytes > gpu.maxBufferLength)
            throw std::runtime_error("Node buffer exceeds Metal limit. Use CAHOKIA_NODES=cpu");
        auto b = [gpu newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        if (!b) throw std::runtime_error("Metal node allocation failed");
        if (src) std::memcpy(b.contents, src, bytes);
        return b;
    }
    Buf dense(const Grid &grid, Bounds box) {
        Buf b = buffer(box.volume()*sizeof(float));
        Dense field(box, static_cast<float *>(b.contents));
        openvdb::tools::copyToDense(grid, field);
        return b;
    }
    template<typename Config>
    void run(Pipeline pipe, const Config &cfg, std::initializer_list<Buf> buffers, size_t n) {
        @autoreleasepool {
            auto cmd = [queue commandBuffer];
            auto enc = [cmd computeCommandEncoder];
            [enc setComputePipelineState:pipe];
            [enc setBytes:&cfg length:sizeof cfg atIndex:0];
            unsigned index = 1;
            for (Buf b : buffers) [enc setBuffer:b offset:0 atIndex:index++];
            [enc dispatchThreads:MTLSizeMake(n,1,1) threadsPerThreadgroup:MTLSizeMake(128,1,1)];
            [enc endEncoding];
            [cmd commit];
            [cmd waitUntilCompleted];
            if (cmd.status != MTLCommandBufferStatusCompleted)
                throw std::runtime_error(cmd.error.localizedDescription.UTF8String);
        }
    }
};
} // namespace

void billow(const Grid &source, const Grid &sdf, const Grid *history, Grid &next,
            Grid &memory, int pass, bool detail) {
    @autoreleasepool {
        static Device device;
        static Pipeline pipe = device.pipeline(@"billow");
        billowy::Displacement noise(detail,pass);
        if (!noise.basis || !noise.flow)
            throw std::runtime_error("Metal billows require the seeded XNoise and flow tables");
        auto origin = source.indexToWorld(openvdb::Vec3d(0));
        if (origin.length()>1.e-6 || !source.hasUniformVoxels())
            throw std::runtime_error("Expected native Basic Billowy transform");
        Params cfg{};
        cfg.dx = source.voxelSize()[0];
        cfg.fine = detail;
        cfg.reach = noise.amplitude*(detail ? .6f : .75f);
        cfg.preset = {noise.amplitude,noise.scale,noise.offset,noise.gamma};
        auto region = source.evalActiveVoxelBoundingBox();
        cfg.density = bounds(region);
        auto density = device.dense(source,region);
        auto surface = sdf.evalActiveVoxelBoundingBox();
        surface.expand(3);
        cfg.sdf = bounds(surface);
        auto dist = device.dense(sdf,surface);
        Buf prior = density;
        if (history) {
            auto box = history->evalActiveVoxelBoundingBox();
            cfg.history = bounds(box);
            prior = device.dense(*history,box);
        }
        auto basis = device.buffer(sizeof(*noise.basis),noise.basis);
        auto flow = device.buffer(sizeof(*noise.flow),noise.flow);
        openvdb::tree::LeafManager<Grid::TreeType> leaves(next.tree());
        static_assert(Grid::TreeType::LeafNodeType::SIZE == 512);
        size_t count = leaves.leafCount();
        if (!count) return;
        auto origins = device.buffer(count*sizeof(simd_int4));
        auto output = device.buffer(count*512*sizeof(simd_float2));
        auto coords = static_cast<simd_int4 *>(origins.contents);
        auto slots = static_cast<simd_float2 *>(output.contents);
        leaves.foreach([&](auto &leaf, size_t i) {
            coords[i] = xyz(leaf.origin());
            auto row = slots + i*512;
            for (unsigned j=0; j<512; ++j)
                row[j] = simd_float2{leaf.getValue(j), leaf.isValueOn(j) ? 1.f : -1.f};
        });
        // Keep submissions short even when the VDB covers millions of voxels.
        constexpr size_t chunk = 2048;
        for (size_t i=0; i<count; i+=chunk) {
            cfg.firstLeaf = unsigned(i);
            device.run(pipe,cfg,{origins,density,dist,prior,basis,flow,output},
                       std::min(count-i,chunk)*512);
        }
        leaves.foreach([&](auto &leaf, size_t i) {
            auto *saved = memory.tree().probeLeaf(leaf.origin());
            for (auto it=leaf.beginValueOn(); it; ++it) {
                auto v = slots[i*512+it.pos()];
                if (saved) saved->setValueOnly(it.pos(),v.y);
                it.setValue(v.x);
                if (v.x == 0) it.setValueOff();
            }
        });
    }
}
// Compute the stationary backtrace once. Six ordered pulls alternate two
// shared buffers and the last pass goes straight into the sparse VDB writer.
Grid::Ptr wisps(const Grid &fog, const Grid &sdf, const Bounds &region,
                const hero::Planes &planes, const billowy::Flow &flow) {
    @autoreleasepool {
        Device device;
        auto wind = device.pipeline(@"windOffsets");
        auto advect = device.pipeline(@"transportFog");
        struct WindParams { Box box; simd_int4 plane; };
        WindParams cfg{bounds(region), {planes.xmin, planes.zmin, planes.nz, 0}};
        if (region.min().x() < planes.xmin || region.max().x() >= planes.xmin+planes.nx ||
            region.min().z() < planes.zmin || region.max().z() >= planes.zmin+planes.nz)
            throw std::runtime_error("Wind mask does not cover padded fog");
        size_t count = region.volume();
        auto table = device.buffer(sizeof(flow), &flow);
        auto upper = device.buffer(planes.upper.size()*sizeof(float), planes.upper.data());
        auto vx = device.dense(sdf,region);
        auto vy = device.buffer(count*sizeof(float));
        auto vz = device.buffer(count*sizeof(float));
        auto dispatch = [&](Pipeline pipe, std::initializer_list<Buf> buffers) {
            constexpr size_t chunk = 4*1024*1024;
            for (size_t first=0; first<count; first+=chunk) {
                cfg.plane.w = int(first);
                device.run(pipe,cfg,buffers,std::min(count-first,chunk));
            }
        };
        dispatch(wind,{table,upper,vx,vy,vz});
        auto a = device.dense(fog,region);
        auto b = device.buffer(count*sizeof(float));
        for (int step=0; step<6; ++step) {
            dispatch(advect,{a,b,vx,vy,vz});
            std::swap(a,b);
        }
        auto result = Grid::create();
        result->setTransform(fog.transform().copy());
        result->setGridClass(openvdb::GRID_FOG_VOLUME);
        Dense field(region,static_cast<float *>(a.contents));
        openvdb::tools::copyFromDense(field,*result,0.f);
        return result;
    }
}
} // namespace nodegpu
