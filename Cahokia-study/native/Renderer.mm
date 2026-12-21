#include "Sparse.hpp"
#include "Cloud.hpp"
#include "LightingSettings.h"
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cmath>
#include <cstring>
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
    id<MTLBuffer> pages;
    id<MTLLibrary> sparseLibrary;
    Pipeline sparseLight, sparseOrbit;
    Grid grid;
    std::string shaderDir;

    explicit Impl(const std::string &dir) {
        shaderDir = dir;
        device = MTLCreateSystemDefaultDevice();
        check(device != nil);
        queue = [device newCommandQueue];
        check(queue != nil);
        auto lib = [device newDefaultLibrary];
        if (!lib) {
            // CLI and Makefile builds compile the bundled sources at runtime.
            auto text = lightingSource(dir) + "\n" + read(dir + "/Motion.metal");
            NSError *error = nil;
            lib = [device newLibraryWithSource:[NSString stringWithUTF8String:text.c_str()]
                                       options:nil
                                         error:&error];
            check(lib != nil, error);
        }
        light = pipeline(lib, @"render", false);
        orbit = pipeline(lib, @"orbitRender", false);
        extended = pipeline(lib, @"render", true);
        flow = pipeline(lib, @"flow");
        shoulder = pipeline(lib, @"shoulderFlow");
        warp = pipeline(lib, @"warp");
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
        pages = nil;
        rest = nil;
        target = nil;
        field = nil;
        pixels = nil;
    }
    void upload(const Volume &v) {
        auto g = v.grid;
        if (g.count() != v.density.size())
            throw std::runtime_error("Grid length mismatch");
        if (pages || !rest || grid.nx != g.nx || grid.ny != g.ny || grid.nz != g.nz) {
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
        // The inverse field stores world displacements. Warp converts
        // them to texels using this grid's spacing for either animation.
        simd_float2 params = {hero ? time : frame / 144.f, float(grid.spacing)};
        [enc setComputePipelineState:(hero ? shoulder : flow)];
        [enc setTexture:field atIndex:0];
        [enc setBytes:&params length:sizeof(params) atIndex:0];
        [enc dispatchThreads:extent(field) threadsPerThreadgroup:MTLSizeMake(8, 4, 4)];
        [enc setComputePipelineState:warp];
        [enc setTexture:rest atIndex:0];
        [enc setTexture:field atIndex:1];
        [enc setTexture:target atIndex:2];
        // The original shoulder shot used half the computed displacement.
        // Keep that amplitude independent of grid width and sampling scale.
        const float amplitude = hero ? .5f : 1.f;
        simd_float2 warpParams = {hero && buds ? time : 0.f, float(grid.spacing) / amplitude};
        [enc setBytes:&warpParams length:sizeof(warpParams) atIndex:0];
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
        if (moving && pages) throw std::runtime_error("Motion requires dense input");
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
                bool rotated = settings.steps.w > 0 && view.slice < 0;
                Pipeline pipe = pages ? (rotated ? sparseOrbit : sparseLight)
                                      : (view.frame >= 0 ? extended : rotated ? orbit : light);
                [enc setComputePipelineState:pipe];
                if (pages) [enc setBuffer:pages offset:0 atIndex:4];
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
                           std::function<void(unsigned, const Image &)> progress, bool ground,
                           unsigned firstSample, std::function<bool()> cancelled) {
    View view;
    view.cancelled = std::move(cancelled);
    return walk(dir, view, samples, progress, ground, false, firstSample);
}

void Renderer::bindSparse(const SparseBinding &b) {
    auto &r=*impl;
    if (r.sparseLibrary != b.library) {
        r.sparseLight=r.pipeline(b.library, @"render");
        r.sparseOrbit=r.pipeline(b.library, @"orbitRender");
        r.sparseLibrary=b.library;
    }
    r.reset();
    r.pages=b.pages;
    r.rest=b.atlas;
    r.grid={864,540,544,.48f};
}

Image Renderer::trace(View view, std::function<void(unsigned, const Image &)> progress) {
    if (view.width < 8 || view.width > 800 || view.slice >= 0 || !view.samples)
        throw std::runtime_error("Invalid trace view");
    return walk(impl->shaderDir, view, view.samples, progress, false, true);
}

Image Renderer::walk(const std::string &dir, View view, unsigned samples,
                     std::function<void(unsigned, const Image &)> progress, bool ground, bool viewer,
                     unsigned firstSample) {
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
    auto lib = r.pages ? r.sparseLibrary : [r.device newDefaultLibrary];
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
    // Physical crop dimensions are independent of atlas packing.
    unsigned nx=r.grid.nx, ny=r.grid.ny, nz=r.grid.nz;
    auto major = r.texture((nx+7)/8,(ny+7)/8,(nz+7)/8);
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
    Texture boundsInput=tex;
    if (r.pages) {
        boundsInput=r.texture((nx+7)/8,(ny+7)/8,(nz+7)/8);
        dispatch(r.pipeline(lib, @"blockPeaks"),extent(major),MTLSizeMake(4,4,4),[&](auto enc) {
            [enc setTexture:tex atIndex:0];
            [enc setTexture:boundsInput atIndex:1];
            [enc setBuffer:r.pages offset:0 atIndex:7];
        });
    }
    dispatch(build, extent(major), MTLSizeMake(4, 4, 4), [&](auto enc) {
        [enc setTexture:boundsInput atIndex:0];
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
    // Classic free flights and binary shadow tracking are the default.
    const char *env = std::getenv("CAHOKIA_SAMPLING");
    std::string mode = env ? env : "classic";
    if (mode == "guide") c.sampling = 1;
    else if (mode == "ratio") c.sampling = 2;
    else if (mode == "both") c.sampling = 3;
    else if (mode == "short") c.sampling = 6;
    const bool spatial = mode == "spatial";
    struct Record { unsigned key; float prefix; };
    struct Bin { double sum = 0; unsigned count = 0; };
    size_t bins = spatial ? 24*((size_t(nx)+47)/48)*((size_t(ny)+47)/48)*((size_t(nz)+47)/48) : 0;
    std::vector<Bin> training(bins);
    auto records = spatial ? buffer(4*N*batch*sizeof(Record)) : count;
    auto guide = spatial ? buffer(bins*sizeof(float)) : count;
    c.span = {float(size_t(nx)),float(size_t(ny)),float(size_t(nz)),float(r.grid.spacing*1.62)};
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
        if (spatial) {
            c.sampling = j < 8 ? 8u : 16u;
            if (j < 8) std::memset(records.contents, 0, records.length);
        }
        c.first = firstSample + j;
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
                if (r.pages) [enc setBuffer:r.pages offset:0 atIndex:7];
                [enc setTexture:major atIndex:1];
                [enc setBuffer:a offset:0 atIndex:0];
                [enc setBuffer:b offset:0 atIndex:1];
                [enc setBuffer:count offset:0 atIndex:2];
                [enc setBuffer:results offset:0 atIndex:3];
                [enc setBytes:&c length:sizeof(c) atIndex:4];
                [enc setBuffer:records offset:0 atIndex:5];
                [enc setBuffer:guide offset:0 atIndex:6];
            });
            live = *(unsigned *)count.contents;
            auto tmp = a;
            a = b;
            b = tmp;
        }
        auto data = (simd_float4 *)results.contents;
        if (spatial && j < 8) {
            // Pilot paths contribute to the image too. Freeze the map before
            // guiding subsequent batches. No training crosses render calls.
            auto samplesByPath = static_cast<const Record *>(records.contents);
            for (unsigned i = 0; i < 4*c.count; ++i) {
                auto r = samplesByPath[i];
                if (!r.key) continue;
                auto &bin = training.at(r.key-1);
                bin.sum += std::clamp(data[i/4].x-r.prefix, 0.f, 4.f);
                ++bin.count;
            }
            if (j + batch >= 8) {
                auto scores = static_cast<float *>(guide.contents);
                for (size_t k = 0; k < bins; k += 24) {
                    double total = 0, votes = 0;
                    for (size_t h=k; h<k+24; ++h) {
                        total += training[h].sum;
                        votes += training[h].count;
                    }
                    // Shrink sparse bins toward their cell mean. Clipping
                    // training outliers never clips the rendered radiance.
                    double prior = (total + .3)/(votes + 1);
                    for (size_t h=k; h<k+24; ++h)
                        scores[h] = std::sqrt((training[h].sum + 16*prior)/(training[h].count + 16));
                }
            }
        }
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
