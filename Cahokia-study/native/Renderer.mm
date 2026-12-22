#include "Sparse.hpp"
#include "Cloud.hpp"
#include "LightingSettings.h"
#include "MetalCapture.hpp"
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cmath>
#include <chrono>
#include <iostream>
#include <fstream>
#include <cstring>
#include <cstdlib>
#include <simd/simd.h>
#include <stdexcept>

namespace cloud {
using namespace lighting;
namespace {
using Pipeline = id<MTLComputePipelineState>;
using Texture = id<MTLTexture>;


void check(bool ok, NSError *error = nil)
{
    if (!ok)
    {
        NSLog(@"YO: %@", error);
        throw std::runtime_error(error ? error.localizedDescription.UTF8String
                                 : "Metal resource unavailable");
    }
}

void submit(id<MTLCommandBuffer> cmd, id<MTLComputeCommandEncoder> enc) {
    [enc endEncoding];
    [cmd commit];
    [cmd waitUntilCompleted];
    check(cmd.status == MTLCommandBufferStatusCompleted, cmd.error);
}

void dispatch(id<MTLCommandQueue> q, Pipeline pipe, NSString *label, MTLSize size, MTLSize group,
              auto bind) {
    @autoreleasepool {
        auto cmd = [q commandBuffer];
        cmd.label = label;
        auto enc = [cmd computeCommandEncoder];
        enc.label = label;
        [enc setComputePipelineState:pipe];
        bind(enc);
        [enc dispatchThreads:size threadsPerThreadgroup:group];
        submit(cmd, enc);
    }
};

MTLSize extent(Texture tex) { return MTLSizeMake(tex.width, tex.height, tex.depth); }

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
    unsigned sparseBlocks = 0;
    id<MTLLibrary> sparseLibrary;
    Pipeline sparseLight, sparseOrbit;
    Grid grid;
    
    explicit Impl(const std::string &) {
        capture::Scopes &s = capture::Scopes::instance();
        device = s.device;
        check(device != nil);
        queue = s.preview.queue;
        check(queue != nil);
        auto lib = [device newDefaultLibrary];
        check(lib != nil);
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
    Pipeline pipeline(id<MTLLibrary> lib, NSString *name, bool extraSky,
                      bool sparseDensity = false) {
        MTLFunctionConstantValues *constants = [MTLFunctionConstantValues new];
        [constants setConstantValue:&extraSky type:MTLDataTypeBool atIndex:0];
        [constants setConstantValue:&sparseDensity type:MTLDataTypeBool atIndex:1];
        NSError *error = nil;
        auto fn = [lib newFunctionWithName:name constantValues:constants error:&error];
        check(fn != nil, error);
        auto result = [device newComputePipelineStateWithFunction:fn error:&error];
        check(result != nil, error);
        return result;
    }
    // Rebuild for every trial. Only the final angular moments and boundary
    // statistic are needed after iteration. All scratch storage is private.
    id<MTLBuffer> solveDiffusion(float extinction, const View &view) {
        using Clock = std::chrono::steady_clock;
        auto &stage = capture::Scopes::instance().diffusion;
        capture::Region region(stage);
        auto solveQueue = stage.queue;
        auto started = Clock::now();
        auto cells = size_t(sparseBlocks) * cellsPerBrick;
        auto scratch = [&](NSString *label, size_t bytes) {
            auto b = [device newBufferWithLength:bytes options:MTLResourceStorageModePrivate];
            check(b != nil);
            b.label = label;
            return b;
        };
        auto origins = scratch(@"Diffusion brick origins", sizeof(simd_int4) * sparseBlocks),
             links = scratch(@"Diffusion neighbor links", cells * directions * sizeof(int));
        auto medium = scratch(@"Transmission and sunlight", cells * sizeof(Medium)),
             result = scratch(@"Radiance, flux and escape", cells * sizeof(DiffuseCell));
        simd_float4 sunDirection = {view.sunDirection[0], view.sunDirection[1],
                                    view.sunDirection[2], 0};
        const size_t intensityBytes = cells * directions * sizeof(float);
        auto a = scratch(@"Directional intensity A", intensityBytes);
        auto b = scratch(@"Directional intensity B", intensityBytes);
        auto run = [&](NSString *name, size_t n, auto bind) {
            dispatch(solveQueue, pipeline(sparseLibrary, name), name, MTLSizeMake(n, 1, 1),
                     MTLSizeMake(128, 1, 1), bind);
        };
        run(@"diffusionOrigins", pageCount, [&](auto e) {
            [e setBuffer:pages offset:0 atIndex:0];
            [e setBuffer:origins offset:0 atIndex:1];
        });
        run(@"diffusionMedium", cells, [&](auto e) {
            [e setTexture:rest atIndex:0];
            [e setBuffer:pages offset:0 atIndex:0];
            [e setBuffer:origins offset:0 atIndex:1];
            [e setBuffer:medium offset:0 atIndex:2];
            [e setBuffer:links offset:0 atIndex:3];
            [e setBytes:&extinction length:sizeof(extinction) atIndex:4];
            [e setBytes:&sunDirection length:sizeof(sunDirection) atIndex:5];
        });
        auto pipe = pipeline(sparseLibrary, @"diffuseLight");
        constexpr unsigned steps = 128, stepsPerSubmit = 16;
        static_assert(steps % stepsPerSubmit == 0);
        for (unsigned base = 0; base < steps; base += stepsPerSubmit)
            @autoreleasepool {
                if (view.cancelled && view.cancelled())
                    return nil;
                auto cmd = [solveQueue commandBuffer];
                cmd.label = [NSString stringWithFormat:@"Diffuse light · iterations %u–%u",
                                                       base + 1, base + stepsPerSubmit];
                if (!base) {
                    auto blit = [cmd blitCommandEncoder];
                    blit.label = @"Clear directional intensity A";
                    [blit fillBuffer:a range:NSMakeRange(0, a.length) value:0];
                    [blit endEncoding];
                }
                auto e = [cmd computeCommandEncoder];
                e.label = cmd.label;
                [e setComputePipelineState:pipe];
                [e setBuffer:medium offset:0 atIndex:0];
                [e setBuffer:links offset:0 atIndex:1];
                [e setBuffer:result offset:0 atIndex:4];
                [e setBytes:&sunDirection length:sizeof(sunDirection) atIndex:6];
                for (unsigned k = base; k < base + stepsPerSubmit; ++k) {
                    unsigned last = k + 1 == steps;
                    [e setBytes:&last length:sizeof(last) atIndex:5];
                    [e setBuffer:a offset:0 atIndex:2];
                    [e setBuffer:b offset:0 atIndex:3];
                    [e dispatchThreads:MTLSizeMake(cells, 1, 1)
                        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    std::swap(a, b);
                }
                submit(cmd, e);
            }
        std::cerr << "diffusion cells " << cells << " solve_s "
                  << std::chrono::duration<double>(Clock::now() - started).count() << "\n";
        return result;
    }

    Texture texture(NSString *label, unsigned w, unsigned h, unsigned d,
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
        result.label = label;
        return result;
    }
    void reset() {
        pages = nil;
        sparseBlocks = 0;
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
            rest = texture(@"Dense source density", g.nx, g.ny, g.nz);
        }
        grid = g;
        [rest replaceRegion:MTLRegionMake3D(0, 0, 0, g.nx, g.ny, g.nz)
                mipmapLevel:0
                      slice:0
                  withBytes:v.density.data()
                bytesPerRow:sizeof(float) * g.nx
              bytesPerImage:sizeof(float) * g.nx * g.ny];
    }
    Texture deform(int frame, float time, bool buds) {
        bool hero = time >= 0;
        int height = grid.ny + (hero ? 0 : int(std::round(60 / grid.spacing)));
        if (target && target.height != height)
            target = field = nil;
        if (!target || !field) {
            target = texture(@"Deformed density", grid.nx, height, grid.nz);
            field = texture(@"Inverse displacement", (grid.nx + 3) / 4 + 1, (height + 3) / 4 + 1,
                            (grid.nz + 3) / 4 + 1, MTLPixelFormatRGBA16Float);
        }
        auto cmd = [queue commandBuffer];
        cmd.label = hero ? @"Animate shoulder" : @"Animate assembly";
        auto enc = [cmd computeCommandEncoder];
        enc.label = @"Compute displacement and warp density";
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
        if (view.shoulder >= 0 && (grid.nx != cropX || grid.ny != cropY || grid.nz != cropZ ||
                                   view.frame >= 0 || view.shoulder > 1))
            throw std::runtime_error("Shoulder requires the native HERO_CLOUD crop");
        bool moving = view.frame >= 0 || view.shoulder >= 0;
        if (!moving) {
            target = nil;
            field = nil;
        }
        
        if (moving && pages) throw std::runtime_error("Motion requires dense input");
        capture::Region region(capture::Scopes::instance().preview);
        Texture density = moving ? deform(view.frame, view.shoulder, view.buds) : rest;
        unsigned height = view.transport == 4 ? view.width * 180 / 333
        : view.width * (view.frame < 0 ? 5 : 6.25) / 8;
        simd_uint2 size = {view.width, height};
        size_t bytes = sizeof(simd_float4) * size.x * size.y;
        if (pixels.length < bytes) {
            pixels = [device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
            pixels.label = @"Preview linear RGBA";
        }
        check(pixels != nil);
        float step = grid.spacing;
        
        // Half-voxel primary steps and full-voxel sun steps preserve the study's integration rule.
        
        Settings settings = {
            .corner = {grid.corner[0], grid.corner[1], grid.corner[2], float(view.transport)},
            .span = {step * grid.nx, step * grid.ny, step * grid.nz, 0},
            .steps = {step * .5f, step, view.slice, 0}
        };
        settings.sunDirection = {view.sunDirection[0], view.sunDirection[1], view.sunDirection[2],
                                 0};
        settings.sunColor = {view.sunColor[0], view.sunColor[1], view.sunColor[2], 0};
        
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
        NSString *pass = view.slice >= 0       ? @"Slice"
                         : view.transport == 5 ? @"Sky and fill"
                         : view.draft          ? @"Draft preview"
                                               : @"Preview";
        // Short submissions keep the desktop responsive on integrated GPUs.
        for (unsigned x = 0; x < size.x; x += 32)
            @autoreleasepool {
                if (view.cancelled && view.cancelled())
                    return {};
                auto cmd = [queue commandBuffer];
                cmd.label = [NSString
                    stringWithFormat:@"%@ · columns %u–%u", pass, x, std::min(x + 32, size.x) - 1];
                auto enc = [cmd computeCommandEncoder];
                enc.label = cmd.label;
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
    auto &r = *impl;
    if (r.sparseLibrary != b.library) {
        r.sparseLight = r.pipeline(b.library, @"render", false, true);
        r.sparseOrbit = r.pipeline(b.library, @"orbitRender", false, true);
        r.sparseLibrary = b.library;
    }
    r.reset();
    r.pages = b.pages;
    r.sparseBlocks = b.blocks;
    r.rest = b.atlas;
    r.grid = {cropX, cropY, cropZ, spacing};
}

Image Renderer::trace(View view, std::function<void(unsigned, const Image &)> progress,
                      unsigned firstSample) {
    if (view.width < 8 || view.width > 800 || view.slice >= 0 || !view.samples)
        throw std::runtime_error("Invalid trace view");
    return walk({}, view, view.samples, progress, false, true, firstSample);
}

namespace {
// Six rows per pixel. Preserve covariance by accumulating the combined
// signals per sample, before taking any squares. RGB scaling is applied
// by the report using the viewer sun and the per-row atmosphere.
struct Moments {
    double sum, squares, shadow, cross, replaySum;
};
void accumulateOrders(Moments *rows, const ShadowPair &sample, float indirect) {
    auto signals = [](simd_float4 x) {
        double higher = double(x.y) + x.z + x.w;
        return std::array<double,6>{x.x, x.y, x.z, x.w, higher, x.x + higher};
    };
    auto a = signals(sample.primary), b = signals(sample.replica);
    if (std::abs(a[4]-indirect) > 1.e-4*(1+indirect))
        throw std::runtime_error("Order decomposition mismatch");
    for (int k=0; k<6; ++k) {
        rows[k].sum += a[k];
        rows[k].squares += a[k]*a[k];
        rows[k].shadow += .5*(a[k]-b[k])*(a[k]-b[k]);
        rows[k].cross += a[k]*a[5];
        rows[k].replaySum += b[k];
    }
}
} // namespace

Image Renderer::walk(const std::string &, View view, unsigned samples,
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
    check(lib != nil);
    bool sparse = r.pages != nil;
    auto build = r.pipeline(lib, sparse ? @"sparseBrickMax" : @"brickMax");
    auto start = r.pipeline(lib, sparse ? @"sparseStartWalk" : @"startWalk");
    auto advance = r.pipeline(lib, sparse ? @"sparseAdvanceWalk" : @"advanceWalk");
    // Physical crop dimensions are independent of atlas packing.
    unsigned nx = r.grid.nx, ny = r.grid.ny, nz = r.grid.nz;
    auto bricks = [](unsigned n) { return (n + brick - 1) / brick; };
    auto major = r.texture(@"Flight extinction bounds", bricks(nx), bricks(ny), bricks(nz));

    const unsigned width = viewer ? view.width : 333, height = viewer ? width * 5 / 8 : 180;
    const unsigned N = width * height, batch = std::min(8u, 480000u / N);
    auto buffer = [&](NSString *label, size_t bytes) {
        auto b = [r.device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        check(b != nil);
        b.label = label;
        return b;
    };
    const size_t paths = size_t(N) * batch;
    auto a = buffer(@"Path states A", paths * sizeof(Walk));
    auto b = buffer(@"Path states B", paths * sizeof(Walk));
    auto results = buffer(@"Sample radiance", paths * sizeof(simd_float4));
    auto count = buffer(@"Surviving path count", sizeof(unsigned));
    TraceConfig c{};
    c.span = {float(nx), float(ny), float(nz), float(r.grid.spacing * 1.62)};
    c.sunDirection = {view.sunDirection[0], view.sunDirection[1], view.sunDirection[2], 0};
    c.sunColor = {view.sunColor[0], view.sunColor[1], view.sunColor[2], 0};
    const bool diagnostic = !view.varianceDir.empty();
    const bool canDiffuse = viewer && sparse && r.sparseBlocks && !diagnostic;
    const char *env = std::getenv("CAHOKIA_SAMPLING");
    const std::string mode = env && *env ? env : (canDiffuse ? "diffusion" : "classic");
    if (mode == "guide")
        c.sampling = guideSun;
    else if (mode == "ratio")
        c.sampling = ratioShadow;
    else if (mode == "both")
        c.sampling = guideSun | ratioShadow;
    else if (mode == "short")
        c.sampling = ratioShadow | shortShadow;
    else if (mode == "diffusion" && canDiffuse)
        c.sampling = useDiffusion;
    // Metal validates the field binding even when the sparse kernel skips it.
    auto field = c.sampling == useDiffusion
                     ? r.solveDiffusion(c.span.w, view)
                     : buffer(@"Unused diffusion field", sizeof(DiffuseCell));
    if (!field)
        return {};
    const bool deep = mode == "deep";
    const bool spatial = deep || mode == "spatial";
    if (diagnostic && (!viewer || mode != "classic" || samples < 2 || samples > 8192))
        throw std::runtime_error("Expected classic viewer, 2 to 8192 samples");
    if (diagnostic)
        c.sampling = diagnoseShadows;
    std::vector<Moments> moments(diagnostic ? N * 6 : 0);
    auto pairs = buffer(diagnostic ? @"Paired shadow estimates" : @"Unused shadow pairs",
                        (diagnostic ? paths : 1) * sizeof(ShadowPair));
    struct Bin {
        double sum = 0;
        unsigned count = 0;
    };
    auto cells = [](size_t n) { return (n + guideWidth - 1) / guideWidth; };
    size_t bins = spatial ? guideBins * cells(nx) * cells(ny) * cells(nz) : 0;
    std::vector<Bin> training(bins);
    // Metal validates each typed argument even when classic sampling skips
    // the guide. Keep these bindings independent of the live atomic counter.
    auto records = buffer(spatial ? @"Guide training records" : @"Unused guide records",
                          (spatial ? guideSlots * paths : 1u) * sizeof(GuideSample));
    auto guide = buffer(spatial ? @"Directional guide" : @"Unused guide",
                        std::max<size_t>(bins, 1) * sizeof(float));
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
            c.sampling = (j < 8 ? learnSpatial : useSpatial) | (deep ? deepGuide : 0u);
            if (j < 8)
                std::memset(records.contents, 0, records.length);
        }
        c.first = firstSample + j;
        c.count = N * std::min(batch, samples - j);
        {
            auto &stage = capture::Scopes::instance().tracing;
            capture::Region region(stage);
            // Flight bounds are part of the first batch only.
            if (j == 0) {
                Texture boundsInput = tex;
                if (r.pages) {
                    boundsInput =
                        r.texture(@"Peak density per brick", bricks(nx), bricks(ny), bricks(nz));
                    dispatch(stage.queue, r.pipeline(lib, @"blockPeaks"), @"Reduce brick peaks",
                             extent(major), MTLSizeMake(4, 4, 4), [&](auto enc) {
                                 [enc setTexture:tex atIndex:0];
                                 [enc setTexture:boundsInput atIndex:1];
                                 [enc setBuffer:r.pages offset:0 atIndex:7];
                             });
                }

                dispatch(stage.queue, build, @"Build flight bounds", extent(major),
                         MTLSizeMake(4, 4, 4), [&](auto enc) {
                             [enc setTexture:boundsInput atIndex:0];
                             [enc setTexture:major atIndex:1];
                         });
            }
            NSString *batchName =
                [NSString stringWithFormat:@"Samples %u–%u", c.first + 1, c.first + c.count / N];
            dispatch(stage.queue, start, [batchName stringByAppendingString:@" · start paths"],
                     MTLSizeMake(c.count, 1, 1), MTLSizeMake(128, 1, 1), [&](auto enc) {
                         [enc setBuffer:a offset:0 atIndex:0];
                         [enc setBytes:&c length:sizeof(c) atIndex:1];
                     });
            if (diagnostic)
                std::memset(pairs.contents, 0, c.count * sizeof(ShadowPair));
            unsigned live = c.count;
            while (live) {
                if (view.cancelled && view.cancelled())
                    return {};
                c.iterations = live > 10000 ? 256 : live > 512 ? 1024 : 8192;
                *(unsigned *)count.contents = 0;
                NSString *label =
                    [NSString stringWithFormat:@"%@ · advance %u paths", batchName, live];
                dispatch(stage.queue, advance, label, MTLSizeMake(live, 1, 1),
                         MTLSizeMake(128, 1, 1), [&](auto enc) {
                             [enc setTexture:tex atIndex:0];
                             if (r.pages)
                                 [enc setBuffer:r.pages offset:0 atIndex:7];
                             [enc setTexture:major atIndex:1];
                             [enc setBuffer:a offset:0 atIndex:0];
                             [enc setBuffer:b offset:0 atIndex:1];
                             [enc setBuffer:count offset:0 atIndex:2];
                             [enc setBuffer:results offset:0 atIndex:3];
                             [enc setBytes:&c length:sizeof(c) atIndex:4];
                             [enc setBuffer:records offset:0 atIndex:5];
                             [enc setBuffer:guide offset:0 atIndex:6];
                             [enc setBuffer:pairs offset:0 atIndex:8];
                             if (sparse)
                                 [enc setBuffer:field offset:0 atIndex:9];
                         });
                live = *(unsigned *)count.contents;
                auto tmp = a;
                a = b;
                b = tmp;
            }
        }
        auto data = (simd_float4 *)results.contents;
        if (diagnostic) {
            auto pair = static_cast<const ShadowPair *>(pairs.contents);
            for (unsigned i = 0; i < c.count; ++i)
                accumulateOrders(&moments[(i % N) * 6], pair[i], data[i].w);
        }
        if (spatial && j < 8) {
            // Pilot paths contribute to the image too. Freeze the map before
            // guiding subsequent batches. No training crosses render calls.
            auto samplesByPath = static_cast<const GuideSample *>(records.contents);
            for (unsigned i = 0; i < guideSlots * c.count; ++i) {
                auto r = samplesByPath[i];
                if (!r.key)
                    continue;
                auto &bin = training.at(r.key - 1);
                // Score deep directions by RMS future sunlight. A bright late
                // path can dominate variance even when the mean return is low.
                double tail = std::clamp(data[i / guideSlots].x - r.prefix, 0.f, 4.f);
                bin.sum += deep ? tail * tail : tail;
                ++bin.count;
            }
            if (j + batch >= 8) {
                auto scores = static_cast<float *>(guide.contents);
                for (size_t k = 0; k < bins; k += guideBins) {
                    double total = 0, votes = 0;
                    for (size_t h = k; h < k + guideBins; ++h) {
                        total += training[h].sum;
                        votes += training[h].count;
                    }
                    // Shrink sparse bins toward their cell mean. Clipping
                    // training outliers never clips the rendered radiance.
                    double prior = (total + .3) / (votes + 1);
                    for (size_t h = k; h < k + guideBins; ++h)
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
    if (diagnostic) {
        static_assert(sizeof(Moments)==5*sizeof(double));
        std::ofstream file(view.varianceDir+"/moments.bin", std::ios::binary);
        file.exceptions(std::ios::badbit | std::ios::failbit);
        file << width << " " << height << " " << samples << "\n";
        file.write(reinterpret_cast<const char *>(moments.data()), moments.size()*sizeof(Moments));
        fill.write(view.varianceDir+"/fill");
    }
    return image;
}
} // namespace cloud
