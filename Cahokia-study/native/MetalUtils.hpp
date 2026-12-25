#pragma once
#import <Metal/Metal.h>
#include <map>
#include <string>

namespace cloud::metal {
using Pipeline = id<MTLComputePipelineState>;

void check(bool ok, NSError *error = nil, const char *message = "Metal resource unavailable");

// Every shader is in the app's default.metallib.
id<MTLLibrary> defaultLibrary(id<MTLDevice> device);

// Ends the encoder, waits and throws if the GPU reported a failure.
void submit(id<MTLCommandBuffer> cmd, id<MTLComputeCommandEncoder> enc);

// Both allocators transfer ownership to the caller. An autoreleased reference
// would keep large scratch volumes alive past the scope that needs them.
id<MTLBuffer> makeBuffer(id<MTLDevice> device, NSString *label, size_t bytes,
                         MTLResourceOptions options, const void *data = nullptr)
    NS_RETURNS_RETAINED;
id<MTLTexture> makeTexture3D(id<MTLDevice> device, NSString *label, MTLSize size,
                             MTLPixelFormat format, MTLStorageMode storage) NS_RETURNS_RETAINED;

// Compiles each kernel of one library once. Retains the library. Not thread
// safe, so every cache belongs to a single serial worker.
class PipelineCache {
    id<MTLLibrary> lib;
    std::map<std::string, Pipeline> cache;

    Pipeline build(id<MTLFunction> fn, NSString *name, NSError *error);

  public:
    explicit PipelineCache(id<MTLLibrary> library = nil);
    Pipeline get(NSString *name);
    // For kernels that read density. Sets the sparseDensity constant in Volume.metal
    // and the wideBounces constant in WideBounces.metal.
    Pipeline get(NSString *name, bool sparseDensity, bool wideBounces = false);
};
} // namespace cloud::metal
