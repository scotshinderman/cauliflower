#include "NodeCompute.hpp"
#include "BillowyNoise.hpp"
#include "Hero.hpp"
#include "MetalCapture.hpp"
#include "MetalUtils.hpp"
#include "NodeComputeTypes.hpp"
#import <Metal/Metal.h>
#include <algorithm>
#include <cstdlib>
#include <mutex>
#include <openvdb/tools/Dense.h>
#include <openvdb/tree/LeafManager.h>
#include <stdexcept>
#include <string_view>

namespace nodegpu {
namespace {
using Buf = id<MTLBuffer>;
using cloud::metal::Pipeline;
using Dense = openvdb::tools::Dense<float>;
using Bounds = openvdb::CoordBBox;
using Box = nodecompute::Box;
using Params = nodecompute::BillowyParams;
using WindParams = nodecompute::WindParams;
constexpr unsigned leafVoxelCount = nodecompute::leafVoxelCount;
simd_int4 xyz(openvdb::Coord c) {
    simd_int4 result = {};
    result.x = c.x();
    result.y = c.y();
    result.z = c.z();
    return result;
}
Box bounds(Bounds b) {
    Box result = {};
    result.lo = xyz(b.min());
    result.size = xyz(b.dim());
    return result;
}

struct Device {
    id<MTLDevice> gpu;
    id<MTLCommandQueue> queue;
    cloud::metal::PipelineCache kernels;
    std::mutex mutex;

    Device() {
        auto &scopes = cloud::capture::Scopes::instance();
        gpu = scopes.device;
        queue = scopes.generation.queue;
        kernels = cloud::metal::PipelineCache(cloud::metal::defaultLibrary(gpu));
    }
    // Seed runs and commands share one device. The cache itself is not locked.
    static Device &shared() {
        static Device device;
        return device;
    }

    Pipeline pipeline(NSString *name) {
        std::lock_guard lock(mutex);
        return kernels.get(name);
    }

    // Distinct names: as overloads, a 64-bit VDB voxel count selected the value
    // version and allocated eight bytes for a whole volume.
    Buf allocate(size_t bytes, const void *src = nullptr) {
        if (bytes > gpu.maxBufferLength)
            throw std::runtime_error("Node buffer exceeds Metal limit. Use CAHOKIA_NODES=cpu");
        return cloud::metal::makeBuffer(gpu, @"Node compute", bytes, MTLResourceStorageModeShared,
                                        src);
    }

    template <typename T> Buf upload(const T &value) { return allocate(sizeof(T), &value); }

    Buf dense(const Grid &grid, Bounds box) {
        Buf b = allocate(box.volume() * sizeof(float));
        Dense field(box, static_cast<float *>(b.contents));
        openvdb::tools::copyToDense(grid, field);
        return b;
    }

    Grid::Ptr sparse(const Grid &source, Bounds box, Buf values) {
        auto grid = Grid::create();
        grid->setTransform(source.transform().copy());
        grid->setGridClass(openvdb::GRID_FOG_VOLUME);
        Dense field(box, static_cast<float *>(values.contents));
        openvdb::tools::copyFromDense(field, *grid, 0.f);
        return grid;
    }

    template <typename Config>
    void run(Pipeline pipe, const Config &cfg, std::initializer_list<Buf> buffers, size_t n) {
        @autoreleasepool {
            auto cmd = [queue commandBuffer];
            auto enc = [cmd computeCommandEncoder];
            [enc setComputePipelineState:pipe];
            [enc setBytes:&cfg length:sizeof cfg atIndex:0];
            unsigned index = 1;
            for (Buf b : buffers)
                [enc setBuffer:b offset:0 atIndex:index++];
            [enc dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            cloud::metal::submit(cmd, enc);
        }
    }

    template <typename Config, typename Configure>
    void runChunks(Pipeline pipe, Config &cfg, std::initializer_list<Buf> buffers, size_t count,
                   size_t chunk, Configure configure) {
        for (size_t first = 0; first < count; first += chunk) {
            size_t block = std::min(count - first, chunk);
            size_t threads = configure(cfg, first, block);
            run(pipe, cfg, buffers, threads);
        }
    }
};
} // namespace

bool enabled() {
    auto mode = std::getenv("CAHOKIA_NODES");
    return mode && std::string_view(mode) == "metal";
}

void billow(const Grid &source, const Grid &sdf, const Grid *history, Grid &next, Grid &memory,
            int pass, bool detail) {
    @autoreleasepool {
        auto &device = Device::shared();
        auto pipe = device.pipeline(@"billow");
        billowy::Displacement noise(detail, pass);
        if (!noise.basis || !noise.flow)
            throw std::runtime_error("Metal billows require the seeded XNoise and flow tables");
        auto origin = source.indexToWorld(openvdb::Vec3d(0));
        if (origin.length() > 1.e-6 || !source.hasUniformVoxels())
            throw std::runtime_error("Expected native Basic Billowy transform");
        Params cfg{};
        cfg.dx = source.voxelSize()[0];
        cfg.fine = detail;
        cfg.reach = noise.reach;
        cfg.preset = {noise.amplitude, noise.scale, noise.offset, noise.gamma};
        auto region = source.evalActiveVoxelBoundingBox();
        cfg.density = bounds(region);
        auto density = device.dense(source, region);
        auto surface = sdf.evalActiveVoxelBoundingBox();
        surface.expand(3);
        cfg.sdf = bounds(surface);
        auto dist = device.dense(sdf, surface);
        Buf prior = density;
        if (history) {
            auto box = history->evalActiveVoxelBoundingBox();
            cfg.history = bounds(box);
            prior = device.dense(*history, box);
        }
        auto basis = device.upload(*noise.basis);
        auto flow = device.upload(*noise.flow);
        openvdb::tree::LeafManager<Grid::TreeType> leaves(next.tree());
        size_t count = leaves.leafCount();
        if (!count)
            return;
        auto origins = device.allocate(count * sizeof(simd_int4));
        auto output = device.allocate(count * leafVoxelCount * sizeof(simd_float2));
        auto coords = static_cast<simd_int4 *>(origins.contents);
        auto slots = static_cast<simd_float2 *>(output.contents);
        leaves.foreach ([&](auto &leaf, size_t i) {
            coords[i] = xyz(leaf.origin());
            auto row = slots + i * leafVoxelCount;
            for (unsigned j = 0; j < leafVoxelCount; ++j) {
                row[j].x = leaf.getValue(j);
                row[j].y = leaf.isValueOn(j) ? 1.f : -1.f;
            }
        });
        // Keep submissions short even when the VDB covers millions of voxels.
        constexpr size_t chunk = 2048;
        device.runChunks(pipe, cfg, {origins, density, dist, prior, basis, flow, output}, count,
                         chunk, [](Params &params, size_t first, size_t block) {
                             params.firstLeaf = unsigned(first);
                             return block * leafVoxelCount;
                         });
        leaves.foreach ([&](auto &leaf, size_t i) {
            auto *saved = memory.tree().probeLeaf(leaf.origin());
            for (auto it = leaf.beginValueOn(); it; ++it) {
                auto v = slots[i * leafVoxelCount + it.pos()];
                if (saved)
                    saved->setValueOnly(it.pos(), v.y);
                it.setValue(v.x);
                if (v.x == 0)
                    it.setValueOff();
            }
        });
    }
}
// Compute the stationary backtrace once. Six ordered pulls alternate two
// shared buffers and the last pass goes straight into the sparse VDB writer.
Grid::Ptr wisps(const Grid &fog, const Grid &sdf, const Bounds &region, const hero::Planes &planes,
                const billowy::Flow &flow) {
    @autoreleasepool {
        auto &device = Device::shared();
        auto wind = device.pipeline(@"windOffsets");
        auto advect = device.pipeline(@"transportFog");
        WindParams cfg{};
        cfg.box = bounds(region);
        cfg.plane.x = planes.xmin;
        cfg.plane.y = planes.zmin;
        cfg.plane.z = planes.nz;
        cfg.plane.w = 0;
        if (region.min().x() < planes.xmin || region.max().x() >= planes.xmin + planes.nx ||
            region.min().z() < planes.zmin || region.max().z() >= planes.zmin + planes.nz)
            throw std::runtime_error("Wind mask does not cover padded fog");
        size_t count = region.volume();
        auto table = device.upload(flow);
        auto upper = device.allocate(planes.upper.size() * sizeof(float), planes.upper.data());
        auto vx = device.dense(sdf, region);
        auto vy = device.allocate(count * sizeof(float));
        auto vz = device.allocate(count * sizeof(float));
        constexpr size_t chunk = 4 * 1024 * 1024;
        auto dispatch = [&](Pipeline pipe, std::initializer_list<Buf> buffers) {
            device.runChunks(pipe, cfg, buffers, count, chunk,
                             [](WindParams &params, size_t first, size_t block) {
                                 params.plane.w = int(first);
                                 return block;
                             });
        };
        dispatch(wind, {table, upper, vx, vy, vz});
        auto a = device.dense(fog, region);
        auto b = device.allocate(count * sizeof(float));
        for (int step = 0; step < 6; ++step) {
            dispatch(advect, {a, b, vx, vy, vz});
            std::swap(a, b);
        }
        return device.sparse(fog, region, a);
    }
}
} // namespace nodegpu
