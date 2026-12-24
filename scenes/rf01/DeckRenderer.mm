#include "Deck.hpp"
#import "Compute.hpp"
#include <simd/simd.h>
#include <cstring>
#include <stdexcept>
#include <vector>
#include <algorithm>
#include <cmath>

void DeckSettings::tradeWindView() {
    bomex = true;
    down = -12; heading = 0; span = 3600;
    sunAz = -118; sunAlt = 32;
}
using F = simd_float4;
using U = simd_uint4;
struct Camera {
    F sun, forward, right, up, center, box;
    U image, opts;
    F phase;
};

struct DeckGPU {
    Compute gpu;
    id<MTLComputePipelineState> light, path;
    DeckGPU() : light(gpu.pipeline(@"light")), path(gpu.pipeline(@"paths")) {}
};
DeckRenderer::DeckRenderer() : impl(std::make_unique<DeckGPU>()) {}
DeckRenderer::~DeckRenderer() = default;

// Filtering is display-only. Never touch the progressive accumulation buffer.
static NSBitmapImageRep *develop(const F *pixels, int w, int h, int spp, const DeckSettings &o) {
    std::vector<F> copy(pixels, pixels + w * h);
    auto data = copy.data();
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

    // Optional spatial filter on linear Monte Carlo estimates only. The
    // continuous density, direct lighting cache and ray paths stay unchanged.
    if (o.filter) {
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

    for (int i = 0; i < w * h; i++) {
        for (int j = 0; j < 3; j++) {
            float l = data[i][j] / spp;
            if (!std::isfinite(l) || l < 0)
                throw std::runtime_error("Nonfinite pixel");

            float x = l * 1.18f * exp2f(o.ev);
            float y = (x * (2.51f * x + .03f)) / (x * (2.43f * x + .59f) + .14f);
            dst[4 * i + j] = round(255 * pow(std::min(1.f, y), 1 / 2.2f));
        }
        dst[4 * i + 3] = 255;
    }

    return bmp;
}
NSBitmapImageRep *DeckRenderer::render(NSData *volume, int n, DeckSettings o, std::function<bool()> cancelled,
                                       std::function<void(NSBitmapImageRep *, int)> preview) {
    const int w = o.width, h = w * 9 / 16, spp = o.samples, bounce = o.bounces, z = 300, plane = n * n;
    const float dz = o.bomex ? 10.f : 5.f, extent = o.compact ? 3200.f : o.bomex ? 6400.f : 3360.f;
    if ((n != 96 && n != 192) || volume.length != plane * z * sizeof(float) || w < 16 || w % 16 || spp < 1 ||
        bounce < 1 || o.down < (o.bomex ? -85 : 5) || o.down > 90 || o.sunAlt < 1 || o.radius <= 0 ||
        o.asymmetry < 0 || o.asymmetry >= 1)
        throw std::runtime_error("Invalid volume or render settings");
    std::vector<float> a(plane * z);
    memcpy(a.data(), volume.bytes, volume.length);
    auto &gpu = impl->gpu;
    auto light = impl->light, path = impl->path;
    float angle = o.down * M_PI / 180, yaw = o.heading * M_PI / 180;
    float az = o.sunAz * M_PI / 180, elev = o.sunAlt * M_PI / 180;
    float peak = 0;
    int low = z, high = 0;
    for (int i = 0; i < int(a.size()); i++) {
        if (a[i] < 0 || !std::isfinite(a[i]))
            throw std::runtime_error("Invalid cloud density");
        // Qext=2, effective radius in micrometres, water density=1000 kg/m3.
        a[i] *= (1500.f / o.radius) * (1 - o.asymmetry * o.asymmetry);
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
    float bottom = std::max(0, low - 1) * dz, top = std::min(z, high + 2) * dz;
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
    if (!density || !trans || !pix)
        throw std::runtime_error("Insufficient GPU memory");
    c.sun = F{cosf(elev) * sinf(az), cosf(elev) * cosf(az), sinf(elev), 0};
    c.forward = F{cosf(angle) * sinf(yaw), cosf(angle) * cosf(yaw), -sinf(angle), 0};
    c.right = F{cosf(yaw), -sinf(yaw), 0, 0};
    c.up = F{sinf(angle) * sinf(yaw), sinf(angle) * cosf(yaw), cosf(angle), 0};
    c.phase.x = o.asymmetry / (1 + o.asymmetry);
    c.phase.y = extent;
    c.phase.z = z * dz;
    c.center = F{extent/2, extent/2, 770, 0};
    c.box = F{bottom, top, std::max(peak * 1.001f, .001f), o.span};
    c.image = U{unsigned(w), unsigned(h), 0, 0};
    c.opts.x = bounce;
    if (o.bomex) {
        c.opts.y = 1;
        c.center = F{o.eyeX,o.eyeY,o.eyeZ,0};
        // Keep nearby clouds in a single view of the periodic volume.
        c.phase.w = o.compact ? 2500.f : 9000.f;
        if (!peak) c.box.z = 0;
    }

    for (int start = -1; start < spp; start += start < 0 ? 1 : 4) {
        @autoreleasepool {
            if (cancelled && cancelled())
                return nil;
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
            int count = start + int(c.image.w);
            if (preview && count > 0 && count < spp && ((count & (count - 1)) == 0 || count % 256 == 0)) {
                if (cancelled && cancelled())
                    return nil;
                preview(develop((F *)pix.contents, w, h, count, o), count);
            }
        }
    }
    return develop((F *)pix.contents, w, h, spp, o);
}
