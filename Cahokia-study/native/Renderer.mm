#include "Cloud.hpp"
#include "LightingSettings.h"
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cmath>
#include <cstdlib>
#include <fstream>
#include <simd/simd.h>
#include <stdexcept>

namespace cloud {
namespace {
using Pipeline = id<MTLComputePipelineState>;
using Texture = id<MTLTexture>;


std::string read(const std::string &name) {
    std::ifstream source(name);
    if (!source)
        throw std::runtime_error("Missing Metal source " + name);
    return {std::istreambuf_iterator<char>(source), {}};
}
void check(bool ok, NSError *error = nil) {
    if (!ok)
        throw std::runtime_error(error ? error.localizedDescription.UTF8String
                                       : "Metal resource unavailable");
}
void submit(id<MTLCommandBuffer> cmd, id<MTLComputeCommandEncoder> enc) {
    [enc endEncoding];
    [cmd commit];
    [cmd waitUntilCompleted];
    check(cmd.status == MTLCommandBufferStatusCompleted, cmd.error);
}
MTLSize extent(Texture tex) { return MTLSizeMake(tex.width, tex.height, tex.depth); }

std::string lightingSource(const std::string &dir) {
    auto source = read(dir + "/Lighting.metal");
    constexpr char settingsInclude[] = "#include \"LightingSettings.h\"";
    auto offset = source.find(settingsInclude);
    if (offset == std::string::npos)
        throw std::runtime_error("Lighting.metal is missing LightingSettings.h");
    source.replace(offset, sizeof(settingsInclude) - 1, read(dir + "/LightingSettings.h"));
    constexpr char scatterInclude[] = "#include \"Scatter.metal\"";
    source.replace(source.find(scatterInclude), sizeof(scatterInclude)-1, read(dir + "/Scatter.metal"));
    return source;
}
} // namespace

// Owned by a single serial worker. Pipelines survive recipe edits. Only a
// resolution change requires new textures. Motion always reads the rest grid.
struct Renderer::Impl {
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<MTLBuffer> pixels;
    Pipeline light, orbit, extended, flow, warp, shoulder;
    Texture rest, target, field;
    Grid grid;
    std::string shaderDir;

    explicit Impl(const std::string &dir) {
        shaderDir = dir;
        device = MTLCreateSystemDefaultDevice();
        check(device != nil);
        queue = [device newCommandQueue];
        check(queue != nil);
        auto lib = [device newDefaultLibrary];
        if (lib) {
            light = pipeline(lib, @"render", false);
            orbit = pipeline(lib, @"orbitRender", false);
            extended = pipeline(lib, @"render", true);
            flow = pipeline(lib, @"flow");
            shoulder = pipeline(lib, @"shoulderFlow");
            warp = pipeline(lib, @"warp");
        } else {

            // CLI and Makefile builds compile the bundled sources at runtime.
            auto text = lightingSource(dir) + "\n" + read(dir + "/Motion.metal");
            NSError *error = nil;
            lib = [device newLibraryWithSource:[NSString stringWithUTF8String:text.c_str()]
                                       options:nil
                                         error:&error];
            check(lib != nil, error);
            light = pipeline(lib, @"render", false);
            orbit = pipeline(lib, @"orbitRender", false);
            extended = pipeline(lib, @"render", true);
            flow = pipeline(lib, @"flow");
            shoulder = pipeline(lib, @"shoulderFlow");
            warp = pipeline(lib, @"warp");
        }
    }

    Pipeline pipeline(id<MTLLibrary> lib, NSString *name) {
        NSError *error = nil;
        auto fn = [lib newFunctionWithName:name];
        check(fn != nil);
        auto result = [device newComputePipelineStateWithFunction:fn error:&error];
        check(result != nil, error);
        return result;
    }
    Pipeline pipeline(id<MTLLibrary> lib, NSString *name, bool extraSky) {
        MTLFunctionConstantValues *constants = [MTLFunctionConstantValues new];
        [constants setConstantValue:&extraSky type:MTLDataTypeBool atIndex:0];
        NSError *error = nil;
        auto fn = [lib newFunctionWithName:name constantValues:constants error:&error];
        check(fn != nil, error);
        auto result = [device newComputePipelineStateWithFunction:fn error:&error];
        check(result != nil, error);
        return result;
    }
    Texture texture(unsigned w, unsigned h, unsigned d,
                    MTLPixelFormat format = MTLPixelFormatR32Float) {
        auto desc = [MTLTextureDescriptor new];
        desc.textureType = MTLTextureType3D;
        desc.pixelFormat = format;
        desc.width = w;
        desc.height = h;
        desc.depth = d;
        desc.storageMode = MTLStorageModeShared;
        desc.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        auto result = [device newTextureWithDescriptor:desc];
        check(result != nil);
        return result;
    }
    void reset() {
        rest = nil;
        target = nil;
        field = nil;
        pixels = nil;
    }
    void upload(const Volume &v) {
        auto g = v.grid;
        if (g.count() != v.density.size())
            throw std::runtime_error("Grid length mismatch");
        if (!rest || grid.nx != g.nx || grid.ny != g.ny || grid.nz != g.nz) {
            reset();
            rest = texture(g.nx, g.ny, g.nz);
        }
        grid = g;
        [rest replaceRegion:MTLRegionMake3D(0, 0, 0, g.nx, g.ny, g.nz)
                mipmapLevel:0
                      slice:0
                  withBytes:v.density.data()
                bytesPerRow:4 * g.nx
              bytesPerImage:4 * g.nx * g.ny];
    }
    Texture deform(int frame, float time, bool buds) {
        bool hero = time >= 0;
        int height = grid.ny + (hero ? 0 : int(std::round(60 / grid.spacing)));
        if (target && target.height != height) target = field = nil;
        if (!target || !field) {
            target = texture(grid.nx, height, grid.nz);
            field = texture((grid.nx + 3) / 4 + 1, (height + 3) / 4 + 1, (grid.nz + 3) / 4 + 1,
                            MTLPixelFormatRGBA16Float);
        }
        auto cmd = [queue commandBuffer];
        auto enc = [cmd computeCommandEncoder];
        check(enc != nil);
        simd_float2 params = {hero ? time : frame / 144.f, float(grid.spacing)};
        [enc setComputePipelineState:(hero ? shoulder : flow)];
        [enc setTexture:field atIndex:0];
        [enc setBytes:&params length:sizeof(params) atIndex:0];
        [enc dispatchThreads:extent(field) threadsPerThreadgroup:MTLSizeMake(8, 4, 4)];
        [enc setComputePipelineState:warp];
        [enc setTexture:rest atIndex:0];
        [enc setTexture:field atIndex:1];
        [enc setTexture:target atIndex:2];
        float growth = hero && buds ? time : 0;
        [enc setBytes:&growth length:sizeof growth atIndex:0];
        [enc dispatchThreads:extent(target) threadsPerThreadgroup:MTLSizeMake(8, 4, 4)];
        submit(cmd, enc);
        return target;
    }
    
    Image draw(View view)
    {
        if (!rest || !view.width || view.width > 4096 || view.frame > 144)
            throw std::runtime_error("Invalid view or no volume loaded");
        if (view.shoulder >= 0 && (grid.nx != 864 || grid.ny != 540 || grid.nz != 544 ||
                                   view.frame >= 0 || view.shoulder > 1))
            throw std::runtime_error("Shoulder requires the native HERO_CLOUD crop");
        bool moving = view.frame >= 0 || view.shoulder >= 0;
        if (!moving) {
            target = nil;
            field = nil;
        }
        Texture density = moving ? deform(view.frame, view.shoulder, view.buds) : rest;
        unsigned height = view.transport == 4 ? view.width * 180 / 333
                                              : view.width * (view.frame < 0 ? 5 : 6.25) / 8;
        simd_uint2 size = {view.width, height};
        size_t bytes = sizeof(simd_float4) * size.x * size.y;
        if (pixels.length < bytes)
            pixels = [device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        check(pixels != nil);
        float step = grid.spacing;

        // Half-voxel primary steps and full-voxel sun steps preserve the study's integration rule.

        Settings settings = {  
            .corner = {grid.corner[0], grid.corner[1], grid.corner[2], float(view.transport)},
            .span = {step * grid.nx, step * grid.ny, step * grid.nz, 0},
            .steps = {step * .5f, step, view.slice, 0}
            };

        // The front/reset view preserves the original camera arithmetic.
        // Pan is in screen units. Camera rotation never rotates the sun.
        if (view.yaw || view.pitch || view.panX || view.panY || view.zoom != 1) {
            const float cy = std::cos(view.yaw), sy = std::sin(view.yaw);
            const float cp = std::cos(view.pitch), sp = std::sin(view.pitch);
            settings.steps.w = view.zoom;
            settings.right = {cy, 0, -sy, view.panX};
            settings.up = {-sy * sp, cp, -cy * sp, view.panY};
            settings.eye = {sy * cp, sp, cy * cp, 0};
        }
        if (view.draft) {
            settings.steps.x *= 4;
            settings.steps.y *= 3;
        }
        // Short submissions keep the desktop responsive on integrated GPUs.
        for (unsigned x = 0; x < size.x; x += 32)
            @autoreleasepool {
                if (view.cancelled && view.cancelled())
                    return {};
                auto cmd = [queue commandBuffer];
                auto enc = [cmd computeCommandEncoder];
                check(enc != nil);
                [enc setComputePipelineState:(view.frame >= 0                          ? extended
                                              : settings.steps.w > 0 && view.slice < 0 ? orbit
                                                                                       : light)];
                [enc setTexture:density atIndex:0];
                [enc setBuffer:pixels offset:0 atIndex:0];
                [enc setBytes:&settings length:sizeof(settings) atIndex:1];
                [enc setBytes:&size length:sizeof(size) atIndex:2];
                [enc setBytes:&x length:sizeof(x) atIndex:3];
                [enc dispatchThreads:MTLSizeMake(32, size.y, 1)
                    threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
                submit(cmd, enc);
            }
        Image image{size.x, size.y, {}};
        image.pixels.resize(size.x * size.y);
        memcpy(image.pixels.data(), pixels.contents, bytes);
        return image;
    }
};
Renderer::Renderer(const std::string &dir) : impl(std::make_shared<Impl>(dir)) {}
void Renderer::upload(Volume v) { impl->upload(v); }
size_t Renderer::allocatedBytes() const {
    return impl->rest.allocatedSize + impl->target.allocatedSize + impl->field.allocatedSize +
           impl->pixels.allocatedSize;
}
void Renderer::reset() { impl->reset(); }
Image Renderer::draw(View v) { return impl->draw(v); }
// Compile the offline kernels separately so the live preview stays small.
Image Renderer::studioPath(const std::string &dir, unsigned samples,
                           std::function<void(unsigned, const Image &)> progress, bool ground) {
    return walk(dir, {}, samples, progress, ground, false);
}

Image Renderer::trace(View view, std::function<void(unsigned, const Image &)> progress) {
    if (view.width < 8 || view.width > 800 || view.slice >= 0 || !view.samples)
        throw std::runtime_error("Invalid trace view");
    return walk(impl->shaderDir, view, view.samples, progress, false, true);
}

Image Renderer::walk(const std::string &dir, View view, unsigned samples,
                     std::function<void(unsigned, const Image &)> progress, bool ground, bool viewer) {
    auto &r = *impl;
    Image fill{};
    if (viewer) {
        view.transport = 5;
        fill = draw(view);
        if (fill.pixels.empty()) return {};
    }
    auto tex = r.rest;
    if (!tex || !samples)
        throw std::runtime_error("Missing grid or samples");
    auto lib = [r.device newDefaultLibrary];
    if (!lib) {
        auto source = lightingSource(dir);
        NSError *err = nil;
        lib = [r.device newLibraryWithSource:[NSString stringWithUTF8String:source.c_str()]
                                    options:nil error:&err];
        check(lib != nil, err);
    }
    auto build = r.pipeline(lib, @"brickMax");
    auto start = r.pipeline(lib, @"startWalk");
    auto advance = r.pipeline(lib, @"advanceWalk");
    auto major = r.texture(unsigned((tex.width+7)/8), unsigned((tex.height+7)/8),
                           unsigned((tex.depth+7)/8));
    auto dispatch = [&](Pipeline pipe, MTLSize size, MTLSize group, auto bind) {
        @autoreleasepool {
            auto cmd = [r.queue commandBuffer];
            auto enc = [cmd computeCommandEncoder];
            [enc setComputePipelineState:pipe];
            bind(enc);
            [enc dispatchThreads:size threadsPerThreadgroup:group];
            submit(cmd, enc);
        }
    };
    dispatch(build, extent(major), MTLSizeMake(4, 4, 4), [&](auto enc) {
        [enc setTexture:tex atIndex:0];
        [enc setTexture:major atIndex:1];
    });
    const unsigned width = viewer ? view.width : 333, height = viewer ? width*5/8 : 180;
    const unsigned N = width*height, batch = std::min(8u, 480000u/N);
    auto buffer = [&](size_t bytes) {
        auto b = [r.device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        check(b != nil);
        return b;
    };
    auto a = buffer(N * batch * 80), b = buffer(N * batch * 80);
    auto results = buffer(N * batch * 16), count = buffer(4);
    struct Config {
        simd_float4 span;
        unsigned width, height, first, count, iterations, viewer, ground;
        float zoom;
        simd_float4 right, up, eye;
        unsigned sampling;
    } c{};
    // A/B controls apply to both the viewer and headless studio renderer.
    // Use fractional shadows by default. Sun guidance remains opt-in
    // because this proposal raised variance slightly on seed 999.
    c.sampling = 2;
    if (const char *mode = std::getenv("CAHOKIA_SAMPLING")) {
        if (std::string(mode) == "classic") c.sampling = 0;
        else if (std::string(mode) == "guide") c.sampling = 1;
        else if (std::string(mode) == "both") c.sampling = 3;
        else if (std::string(mode) == "short") c.sampling = 6;
    }
    c.span = {float(tex.width),float(tex.height),float(tex.depth),float(r.grid.spacing*1.62)};
    c.width = width;
    c.height = height;
    c.viewer = viewer;
    c.ground = ground;
    c.zoom = view.zoom;
    const float cy = std::cos(view.yaw), sy = std::sin(view.yaw);
    const float cp = std::cos(view.pitch), sp = std::sin(view.pitch);
    c.right = {cy, 0, -sy, view.panX};
    c.up = {-sy*sp, cp, -cy*sp, view.panY};
    c.eye = {sy*cp, sp, cy*cp, 0};
    Image image{width, height, {}};
    image.pixels.resize(N);
    std::vector<simd_double4> sum(N, simd_double4{});
    for (unsigned j = 0; j < samples; j += batch) {
        c.first = j;
        c.count = N * std::min(batch, samples - j);
        dispatch(start, MTLSizeMake(c.count, 1, 1), MTLSizeMake(128, 1, 1), [&](auto enc) {
            [enc setBuffer:a offset:0 atIndex:0];
            [enc setBytes:&c length:sizeof(c) atIndex:1];
        });
        unsigned live = c.count;
        while (live) {
            if (view.cancelled && view.cancelled()) return {};
            c.iterations = live > 10000 ? 256 : live > 512 ? 1024 : 8192;
            *(unsigned *)count.contents = 0;
            dispatch(advance, MTLSizeMake(live, 1, 1), MTLSizeMake(128, 1, 1), [&](auto enc) {
                [enc setTexture:tex atIndex:0];
                [enc setTexture:major atIndex:1];
                [enc setBuffer:a offset:0 atIndex:0];
                [enc setBuffer:b offset:0 atIndex:1];
                [enc setBuffer:count offset:0 atIndex:2];
                [enc setBuffer:results offset:0 atIndex:3];
                [enc setBytes:&c length:sizeof(c) atIndex:4];
            });
            live = *(unsigned *)count.contents;
            auto tmp = a;
            a = b;
            b = tmp;
        }
        auto data = (simd_float4 *)results.contents;
        for (unsigned i = 0; i < c.count; i++)
            for (int k = 0; k < 4; k++)
                sum[i % N][k] += data[i][k];
        unsigned done = j + c.count / N;
        for (unsigned i = 0; i < N; i++)
            for (int k = 0; k < 4; k++)
                image.pixels[i][k] = viewer && k == 3 ? fill.pixels[i][3] :
                    sum[i][k] / done + (viewer ? fill.pixels[i][k] : 0);
        progress(done, image);
    }
    return image;
}
} // namespace cloud
