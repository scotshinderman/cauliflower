#include <memory>
#import "Live.h"
#include "Surface.hpp"
#import <AppKit/AppKit.h>
#include "Particles.hpp"
#include "ModelPipeline.hpp"

static NSString *shader(NSString *name) {
    return [NSBundle.mainBundle pathForResource:name ofType:@"metal"];
}

static MTLCompileOptions *simplexOptions() {
    auto options = [MTLCompileOptions new];
    options.preprocessorMacros = @{@"MODEL_SIMPLEX" : @1};
    return options;
}

// Use the same camera, exposure and display transform as the saved Guides frame.
static uint8_t filmic(float value) {
    float x = value * 1.5f;
    float t = std::clamp(x * (2.51f * x + .03f) / (x * (2.43f * x + .59f) + .14f), 0.f, 1.f);
    float s = t <= .0031308f ? 12.92f * t : 1.055f * std::pow(t, 1.f / 2.4f) - .055f;
    return uint8_t(std::lround(s * 255));
}

struct LiveScene {
    Compute model{shader(@"Model"), simplexOptions()};
    ModelPipeline p{model, true};
    simd_uint2 size = {960, 540};
    id<MTLComputePipelineState> march;
    Texture density;
    Buffer pixels;

    LiveScene() {
        // Compile the renderer on the same device as the model, even on multi-GPU Macs.
        NSError *error = nil;
        auto source = [NSString stringWithContentsOfFile:shader(@"Renderer")
                                                encoding:NSUTF8StringEncoding
                                                   error:&error];
        if (!source)
            throw std::runtime_error(error.localizedDescription.UTF8String);
        auto lib = [model.device newLibraryWithSource:source options:nil error:&error];
        if (!lib)
            throw std::runtime_error(error.localizedDescription.UTF8String);
        march = [model.device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"render"]
                                                            error:&error];
        if (!march)
            throw std::runtime_error(error.localizedDescription.UTF8String);

        // Geometry and guide translations never change during noise edits.
        std::vector<unsigned> roots;
        auto base = generatePoints(&roots);
        auto state = growth::pose(base, roots, 45.f / 60.f, true, growth::Motion::Bank);
        p.grid.dims.w = unsigned(state.size());
        auto centers = p.allocate(state.size() * sizeof(simd_float4));
        for (size_t i = 0; i < state.size(); ++i)
            static_cast<simd_float4 *>(centers.contents)[i] = state[i].current;
        auto poses = p.allocate(state.size() * sizeof(growth::Transform));
        memcpy(poses.contents, state.data(), poses.length);
        p.run(@"spheres", 1, centers, p.field);
        p.run(@"guideField", 4, poses, p.rest);
        Compute::finish(p.cmd);
        p.cmd = nil;

        auto desc = [MTLTextureDescriptor new];
        desc.textureType = MTLTextureType3D;
        desc.pixelFormat = MTLPixelFormatR32Float;
        desc.width = p.grid.dims.x;
        desc.height = p.grid.dims.y;
        desc.depth = p.grid.dims.z;
        desc.storageMode = MTLStorageModePrivate;
        desc.usage = MTLTextureUsageShaderRead;
        density = [model.device newTextureWithDescriptor:desc];
        if (!density)
            throw std::runtime_error("Density texture allocation failed");
        pixels = p.allocate(sizeof(simd_float4) * size.x * size.y);
    }

    NSString *draw(simd_float4 settings, unsigned octaves, unsigned detail) {
        p.feedback(settings, true, octaves, detail);
        return renderFrame(p.density(true), 12);
    }
    template <typename T> Buffer upload(const std::vector<T> &data) {
        auto b = p.allocate(data.size() * sizeof(T));
        memcpy(b.contents, data.data(), b.length);
        return b;
    }
    NSString *surfaceFrame(surface::Options opt, float time) {
        surface::Tree tree(opt);
        // Reserve room for six shells so generation stepping keeps the
        // original camera scale. Only expand for unusually large lobes.
        float span =
            std::max(1.64f, 1.08f + opt.protrusion * opt.ratio * (1 + opt.jitter) / (1 - opt.ratio));
        for (auto b : tree.balls)
            span = std::max(span, 1.025f * std::max(std::abs(b.y) + b.w, 1.125f * (std::abs(b.z) + b.w)));
        tree.pose(time);
        std::vector<unsigned> offsets, ids;
        for (const auto &bin : tree.bins) {
            offsets.push_back(unsigned(ids.size()));
            ids.insert(ids.end(), bin.begin(), bin.end());
        }
        offsets.push_back(unsigned(ids.size()));
        simd_float2 params = {2 * span / p.grid.dims.y, opt.blend};
        p.run(@"surfaceDensity", 1, upload(tree.balls), upload(offsets), upload(ids), p.output, params);
        NSString *url = renderFrame(p.output, 13);
        return [NSString stringWithFormat:@"%zu|%zu|%d|%@", tree.counts.size() - 1, tree.balls.size(),
                                          tree.capped, url];
    }

    NSString *renderFrame(Buffer field, float view) {

        // Keep the volume on the GPU. Only the final 2D radiance comes back.
        auto cmd = p.cmd;
        p.cmd = nil;
        auto n = p.grid.dims;
        auto copy = [cmd blitCommandEncoder];
        [copy copyFromBuffer:field
                   sourceOffset:0
              sourceBytesPerRow:n.x * 4
            sourceBytesPerImage:n.x * n.y * 4
                     sourceSize:MTLSizeMake(n.x, n.y, n.z)
                      toTexture:density
               destinationSlice:0
               destinationLevel:0
              destinationOrigin:MTLOriginMake(0, 0, 0)];
        [copy endEncoding];
        float h = p.grid.origin.w;
        simd_float4 camera[3] = {};
        for (int k = 0; k < 3; ++k) {
            camera[0][k] = p.grid.origin[k] - .5f * h;
            camera[1][k] = h * n[k];
        }
        camera[2] = {.5f * h, h, view, 0.f};
        auto enc = [cmd computeCommandEncoder];
        [enc setComputePipelineState:march];
        [enc setTexture:density atIndex:0];
        [enc setBuffer:pixels offset:0 atIndex:0];
        [enc setBytes:camera length:sizeof(camera) atIndex:1];
        [enc setBytes:&size length:sizeof(size) atIndex:2];
        [enc dispatchThreadgroups:MTLSizeMake((size.x + 7) / 8, (size.y + 7) / 8, 1)
            threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
        [enc endEncoding];
        Compute::finish(cmd);

        auto image = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr
                                                             pixelsWide:size.x
                                                             pixelsHigh:size.y
                                                          bitsPerSample:8
                                                        samplesPerPixel:3
                                                               hasAlpha:NO
                                                               isPlanar:NO
                                                         colorSpaceName:NSDeviceRGBColorSpace
                                                            bytesPerRow:size.x * 3
                                                           bitsPerPixel:24];
        if (!image)
            throw std::runtime_error("Frame allocation failed");
        auto bytes = image.bitmapData;
        auto rgb = static_cast<const simd_float4 *>(pixels.contents);
        for (unsigned i = 0; i < size.x * size.y; ++i)
            for (int k = 0; k < 3; ++k)
                bytes[3 * i + k] = filmic(rgb[i][k]);
        auto png = [image representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        if (!png)
            throw std::runtime_error("PNG encoding failed");
        return [@"data:image/png;base64," stringByAppendingString:[png base64EncodedStringWithOptions:0]];
    }
};

// Both modes share one serial worker and reuse the volume and camera buffers.
static std::unique_ptr<LiveScene> scene;
NSString *renderGuides(float basis, float scale, float amplitude, float warp, unsigned octaves,
                       unsigned detail) {

    try {
        if (!(basis >= 0 && basis <= 4 && basis == std::floor(basis) && scale >= .5f && scale <= 5.f &&
              amplitude >= 0 && amplitude <= 2 && warp >= 0 && warp <= 2))
            throw std::runtime_error("Invalid noise controls");
        if (!scene)
            scene = std::make_unique<LiveScene>();
        return scene->draw({basis, scale, amplitude, warp}, octaves, detail);
    } catch (const std::exception &e) {
        scene.reset();
        return [NSString stringWithUTF8String:e.what()];
    }
}

NSString *renderSurface(unsigned generation, float ratio, float coverage, float protrusion, float blend,
                        float upward, float jitter, float crest, unsigned seed, float time) {
    try {
        if (!scene)
            scene = std::make_unique<LiveScene>();
        return scene->surfaceFrame(
            {generation, ratio, coverage, protrusion, blend, upward, jitter, crest, seed}, time);
    } catch (const std::exception &e) {
        scene.reset();
        return [NSString stringWithUTF8String:e.what()];
    }
}
