#import <AppKit/AppKit.h>
#import "Compute.hpp"
#include <simd/simd.h>
#include <vector>
#include <algorithm>
#include <cmath>
using F = simd_float4;
using U = simd_uint4;
struct Camera {
    F sun, forward, right, up, center, box;
    U image, opts;
};
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 7) {
            fprintf(stderr, "deck INPUT.lwc OUTPUT.png WIDTH SAMPLES ELEVATION MAX_BOUNCES [VIEW_METRES]\n");
            return 2;
        }
        int w = atoi(argv[3]), h = w * 9 / 16, spp = atoi(argv[4]), bounce = atoi(argv[6]);
        float angle = atof(argv[5]) * M_PI / 180;
        if (w < 16 || w % 16 || spp < 1 || angle < .1 || angle > M_PI * .501 || bounce < 1)
            return 2;
        constexpr int n = 192, z = 300, plane = n * n;
        std::vector<float> a(plane * z);
        auto file = fopen(argv[1], "rb");
        if (!file || fread(a.data(), 4, a.size(), file) != a.size() || fgetc(file) != EOF)
            return 3;
        fclose(file);
        float peak = 0;
        int low = z, high = 0;
        for (int i = 0; i < int(a.size()); i++) {
            if (a[i] < 0 || !std::isfinite(a[i]))
                return 4;
            // Qext=2, effective radius=10 micrometres, water density=1000 kg/m3.
            a[i] *= 150.f * (1 - .85f * .85f);
            if (a[i] > 0) {
                low = std::min(low, i / plane);
                high = std::max(high, i / plane);
                peak = std::max(peak, a[i]);
            }
        }
        if (!peak) {
            low = 0;
            high = z - 1;
        }
        float bottom = std::max(0, low * 5 - 5), top = std::min(1500, high * 5 + 10);
        printf("cloud bracket %.1f to %.1f m, peak reduced extinction %.6f /m\n", bottom, top, peak);
        Compute gpu(@"deck.metal");
        auto desc = [MTLTextureDescriptor new];
        desc.textureType = MTLTextureType3D;
        desc.width = n;
        desc.height = n;
        desc.depth = z;
        desc.pixelFormat = MTLPixelFormatR32Float;
        desc.storageMode = MTLStorageModeShared;
        desc.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        auto density = [gpu.device newTextureWithDescriptor:desc],
             trans = [gpu.device newTextureWithDescriptor:desc];
        [density replaceRegion:MTLRegionMake3D(0, 0, 0, n, n, z)
                   mipmapLevel:0
                         slice:0
                     withBytes:a.data()
                   bytesPerRow:n * 4
                 bytesPerImage:plane * 4];
        auto pix = [gpu.device newBufferWithLength:w * h * sizeof(F) options:MTLResourceStorageModeShared];
        Camera c{};
        c.sun = simd_normalize(F{-.93f, -.18f, .19f, 0});
        c.forward = F{0, cosf(angle), -sinf(angle), 0};
        c.right = F{1, 0, 0, 0};
        c.up = F{0, sinf(angle), cosf(angle), 0};
        c.center = F{1680, 1680, 770, 0};
        c.box = F{bottom, top, std::max(peak * 1.001f, .001f), argc > 7 ? float(atof(argv[7])) : 2880.f};
        c.image = U{unsigned(w), unsigned(h), 0, 0};
        c.opts.x = bounce;
        auto light = gpu.pipeline(@"light"), path = gpu.pipeline(@"paths");
        for (int start = -1; start < spp; start += start < 0 ? 1 : 4) {
            @autoreleasepool {
                auto cmd = [gpu.queue commandBuffer];
                auto enc = [cmd computeCommandEncoder];
                [enc setComputePipelineState:start < 0 ? light : path];
                [enc setTexture:density atIndex:0];
                [enc setTexture:trans atIndex:1];
                if (start < 0) {
                    [enc setBytes:&c length:sizeof c atIndex:0];
                    [enc dispatchThreads:MTLSizeMake(n, n, z) threadsPerThreadgroup:MTLSizeMake(8, 8, 2)];
                } else {
                    c.image.z = start;
                    c.image.w = std::min(4, spp - start);
                    [enc setBuffer:pix offset:0 atIndex:0];
                    [enc setBytes:&c length:sizeof c atIndex:1];
                    [enc dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
                }
                [enc endEncoding];
                Compute::finish(cmd);
            }
        }
        auto bmp = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil
                                                           pixelsWide:w
                                                           pixelsHigh:h
                                                        bitsPerSample:8
                                                      samplesPerPixel:4
                                                             hasAlpha:YES
                                                             isPlanar:NO
                                                       colorSpaceName:NSDeviceRGBColorSpace
                                                          bytesPerRow:w * 4
                                                         bitsPerPixel:32];
        auto dst = bmp.bitmapData;
        auto data = (F *)pix.contents;
        // Optional spatial filter on linear Monte Carlo estimates only. The
        // continuous density, direct lighting cache and ray paths stay unchanged.
        if (getenv("RF_FILTER")) {
            std::vector<F> raw(data, data + w * h);
            int r = w >= 1200 ? 4 : 3;
            for (int y = 0; y < h; y++)
                for (int x = 0; x < w; x++) {
                    F center = raw[y * w + x], total = 0;
                    float weight = 0;
                    float spread = .024f * spp + .16f * center.y;
                    for (int j = std::max(0, y - r); j <= std::min(h - 1, y + r); j++)
                        for (int i = std::max(0, x - r); i <= std::min(w - 1, x + r); i++) {
                            F q = raw[j * w + i];
                            float ds = (i - x) * (i - x) + (j - y) * (j - y);
                            float dl = (q.y - center.y) / spread;
                            float k = expf(-2 * ds / (r * r) - .5f * dl * dl);
                            total += k * q;
                            weight += k;
                        }
                    data[y * w + x] = total / weight;
                }
        }
        double avg = 0;
        for (int i = 0; i < w * h; i++) {
            for (int j = 0; j < 3; j++) {
                float l = data[i][j] / spp;
                if (!std::isfinite(l) || l < 0)
                    return 5;
                avg += l;
                float x = l * 1.18f;
                float y = (x * (2.51f * x + .03f)) / (x * (2.43f * x + .59f) + .14f);
                dst[4 * i + j] = round(255 * pow(std::min(1.f, y), 1 / 2.2f));
            }
            dst[4 * i + 3] = 255;
        }
        printf("mean linear radiance %g\n", avg / (3 * w * h));
        if (![[bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(argv[2])
                                                                                     atomically:YES])
            return 6;
    }
}
