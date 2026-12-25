#include "MetalUtils.hpp"
#include <cstring>
#include <stdexcept>

namespace cloud::metal {

void check(bool ok, NSError *error, const char *message) {
    if (!ok)
        throw std::runtime_error(error ? error.localizedDescription.UTF8String : message);
}

id<MTLLibrary> defaultLibrary(id<MTLDevice> device) {
    id<MTLLibrary> library = [device newDefaultLibrary];
    check(library != nil, nil, "The app has no default.metallib");
    return library;
}

void submit(id<MTLCommandBuffer> cmd, id<MTLComputeCommandEncoder> enc) {
    [enc endEncoding];
    [cmd commit];
    [cmd waitUntilCompleted];
    check(cmd.status == MTLCommandBufferStatusCompleted, cmd.error, "Metal command failed");
}

id<MTLBuffer> makeBuffer(id<MTLDevice> device, NSString *label, size_t bytes,
                         MTLResourceOptions options, const void *data) {
    check(bytes && bytes <= device.maxBufferLength, nil, "Invalid Metal buffer size");
    id<MTLBuffer> buffer = [device newBufferWithLength:bytes options:options];
    check(buffer != nil, nil, "Metal buffer allocation failed");
    buffer.label = label;
    if (data)
        std::memcpy(buffer.contents, data, bytes);
    return buffer;
}

id<MTLTexture> makeTexture3D(id<MTLDevice> device, NSString *label, MTLSize size,
                             MTLPixelFormat format, MTLStorageMode storage) {
    auto desc = [MTLTextureDescriptor new];
    desc.textureType = MTLTextureType3D;
    desc.pixelFormat = format;
    desc.width = size.width;
    desc.height = size.height;
    desc.depth = size.depth;
    desc.storageMode = storage;
    desc.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    id<MTLTexture> texture = [device newTextureWithDescriptor:desc];
    check(texture != nil, nil, "Metal texture allocation failed");
    texture.label = label;
    return texture;
}

PipelineCache::PipelineCache(id<MTLLibrary> library) : lib(library) {}

Pipeline PipelineCache::build(id<MTLFunction> fn, NSString *name, NSError *error) {
    // Metal aborts on a nil function, so report a missing kernel by name.
    const std::string missing = "Missing Metal kernel " + std::string(name.UTF8String);
    check(fn != nil, error, missing.c_str());
    Pipeline pipe = [lib.device newComputePipelineStateWithFunction:fn error:&error];
    check(pipe != nil, error);
    return pipe;
}

Pipeline PipelineCache::get(NSString *name) {
    auto &pipe = cache[name.UTF8String];
    if (!pipe)
        pipe = build([lib newFunctionWithName:name], name, nil);
    return pipe;
}

Pipeline PipelineCache::get(NSString *name, bool sparseDensity, bool wideBounces) {
    auto key = std::string(name.UTF8String) + (sparseDensity ? "+sparse" : "+dense") +
               (wideBounces ? "+wide" : "");
    auto &pipe = cache[key];
    if (!pipe) {
        auto constants = [MTLFunctionConstantValues new];
        [constants setConstantValue:&sparseDensity type:MTLDataTypeBool atIndex:0];
        [constants setConstantValue:&wideBounces type:MTLDataTypeBool atIndex:1];
        NSError *error = nil;
        id<MTLFunction> fn = [lib newFunctionWithName:name constantValues:constants error:&error];
        pipe = build(fn, name, error);
    }
    return pipe;
}
} // namespace cloud::metal
