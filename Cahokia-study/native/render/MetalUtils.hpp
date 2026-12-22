#pragma once
#import <Metal/Metal.h>
#include <map>
#include <string>
#include <tuple>

namespace cloud::metal {

void check(bool ok, NSError *error = nil);

id<MTLLibrary> loadLibrary(id<MTLDevice> device, const std::string &shaderDir,
                           NSString *bundleName = @"default");

id<MTLBuffer> makeBuffer(id<MTLDevice> device, NSString *label, size_t bytes,
                         MTLResourceOptions options, const void *data = nullptr);

id<MTLTexture> makeTexture3D(id<MTLDevice> device, NSString *label, unsigned w, unsigned h,
                             unsigned d, MTLPixelFormat format = MTLPixelFormatR32Float,
                             MTLStorageMode storage = MTLStorageModeShared);

id<MTLCommandBuffer> commit(id<MTLCommandBuffer> cmd, id<MTLComputeCommandEncoder> enc);
void wait(id<MTLCommandBuffer> cmd);
void submit(id<MTLCommandBuffer> cmd, id<MTLComputeCommandEncoder> enc);

class PipelineCache {
    id<MTLDevice> device;
    std::map<std::tuple<const void *, std::string, int>, id<MTLComputePipelineState>> cache;

  public:
    explicit PipelineCache(id<MTLDevice> device);
    id<MTLComputePipelineState> get(id<MTLLibrary> lib, NSString *name);
    id<MTLComputePipelineState> get(id<MTLLibrary> lib, NSString *name, bool extraSky);
};

} // namespace cloud::metal
