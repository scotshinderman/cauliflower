#import <AppKit/AppKit.h>
#include "Compute.hpp"
#include <simd/simd.h>
#include <filesystem>
#include <algorithm>
#include <fstream>
#include <iostream>
#include <cmath>

namespace fs = std::filesystem;
static unsigned char display(float v) {
    float x = v * 1.5f;
    float t = std::clamp(x * (2.51f * x + .03f) / (x * (2.43f * x + .59f) + .14f), 0.f, 1.f);
    return std::lround(255.f * (t <= .0031308f ? 12.92f * t : 1.055f * std::pow(t, 1.f / 2.4f) - .055f));
}
int main(int argc, char **argv) {
    @autoreleasepool {
        try {
            if (argc != 5)
                throw std::runtime_error("usage: lobe_render ROOT A|B|C first last");
            fs::path root(argv[1]);
            std::string variant(argv[2]);
            Compute gpu(@RENDER_SHADER);
            auto march = gpu.pipeline(@"render");
            constexpr unsigned N = 256, W = 640;
            auto desc = [MTLTextureDescriptor new];
            desc.textureType = MTLTextureType3D;
            desc.pixelFormat = MTLPixelFormatR32Float;
            desc.width = N;
            desc.height = N;
            desc.depth = N;
            desc.storageMode = MTLStorageModeShared;
            desc.usage = MTLTextureUsageShaderRead;
            auto texture = [gpu.device newTextureWithDescriptor:desc];
            auto pixels = [gpu.device newBufferWithLength:W * W * sizeof(simd_float4)
                                                  options:MTLResourceStorageModeShared];
            if (!texture || !pixels)
                throw std::runtime_error("renderer allocation");
            auto dest = root / "physics";
            fs::create_directories(dest);
            std::vector<float> field(N * N * N);
            for (int s = std::stoi(argv[3]); s <= std::stoi(argv[4]); ++s) {
                @autoreleasepool {
                    auto file = root / variant / (std::to_string(s) + ".f32");
                    std::ifstream input(file, std::ios::binary);
                    if (!input.read((char *)field.data(), 4 * field.size()))
                        throw std::runtime_error(file.string());
                    [texture replaceRegion:MTLRegionMake3D(0, 0, 0, N, N, N)
                               mipmapLevel:0
                                     slice:0
                                 withBytes:field.data()
                               bytesPerRow:N * 4
                             bytesPerImage:N * N * 4];
                    for (int view : {14, 15}) {
                        auto cmd = [gpu.queue commandBuffer];
                        auto enc = [cmd computeCommandEncoder];
                        simd_uint2 size = {W, W};
                        // Optical depth per metre = 0.20 times normalized liquid.
                        simd_float4 camera[3] = {
                            {}, {.1f * N, .1f * N, .1f * N, 0}, {.05f, .1f, float(view), 0}};
                        [enc setComputePipelineState:march];
                        [enc setTexture:texture atIndex:0];
                        [enc setBuffer:pixels offset:0 atIndex:0];
                        [enc setBytes:camera length:sizeof(camera) atIndex:1];
                        [enc setBytes:&size length:sizeof(size) atIndex:2];
                        [enc dispatchThreads:MTLSizeMake(W, W, 1)
                            threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
                        [enc endEncoding];
                        Compute::finish(cmd);
                        auto frame =
                            [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr
                                                                    pixelsWide:W
                                                                    pixelsHigh:W
                                                                 bitsPerSample:8
                                                               samplesPerPixel:3
                                                                      hasAlpha:NO
                                                                      isPlanar:NO
                                                                colorSpaceName:NSDeviceRGBColorSpace
                                                                   bytesPerRow:W * 3
                                                                  bitsPerPixel:24];
                        auto rgb = (const simd_float4 *)pixels.contents;
                        auto bytes = frame.bitmapData;
                        for (unsigned i = 0; i < W * W; i++)
                            for (int k = 0; k < 3; k++) {
                                if (!std::isfinite(rgb[i][k]))
                                    throw std::runtime_error("bad radiance");
                                bytes[3 * i + k] = display(rgb[i][k]);
                            }
                        auto out = dest / (variant + (view == 14 ? "front" : "side") + std::to_string(s) +
                                           ".png");
                        NSData *png = [frame representationUsingType:NSBitmapImageFileTypePNG
                                                          properties:@{}];
                        if (![png writeToFile:[NSString stringWithUTF8String:out.c_str()] atomically:YES])
                            throw std::runtime_error("cannot write frame");
                    }
                }
            }
            return 0;
        } catch (const std::exception &e) {
            std::cerr << e.what() << "\n";
            return 1;
        }
    }
}
