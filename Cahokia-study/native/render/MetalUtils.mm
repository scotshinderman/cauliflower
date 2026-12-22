#import "MetalUtils.hpp"
#import <Foundation/Foundation.h>
#include <cstring>
#include <filesystem>
#include <stdexcept>

namespace cloud::metal {

void check(bool ok, NSError *error) {
    if (!ok)
        throw std::runtime_error(error ? error.localizedDescription.UTF8String
                                       : "Metal resource unavailable");
}

id<MTLLibrary> loadLibrary(id<MTLDevice> device, const std::string &shaderDir,
                           NSString *bundleName) {
    check(device != nil);
    NSError *error = nil;
    if (!shaderDir.empty()) {
        std::filesystem::path candidate =
            std::filesystem::path(shaderDir) / (std::string(bundleName.UTF8String) + ".metallib");
        if (std::filesystem::exists(candidate)) {
            NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:candidate.c_str()]];
            id<MTLLibrary> lib = [device newLibraryWithURL:url error:&error];
            if (lib)
                return lib;
        }
    }
    NSURL *bundleUrl = [NSBundle.mainBundle URLForResource:bundleName withExtension:@"metallib"];
    if (bundleUrl) {
        id<MTLLibrary> lib = [device newLibraryWithURL:bundleUrl error:&error];
        if (lib)
            return lib;
    }
    if ([bundleName isEqualToString:@"default"]) {
        id<MTLLibrary> lib = [device newDefaultLibrary];
        if (lib)
            return lib;
    }
    throw std::runtime_error(error ? error.localizedDescription.UTF8String
                                   : "Cahokia Metal library is unavailable");
}

id<MTLBuffer> makeBuffer(id<MTLDevice> device, NSString *label, size_t bytes,
                         MTLResourceOptions options, const void *data) {
    if (!bytes || bytes > device.maxBufferLength)
        throw std::runtime_error("Invalid or oversized Metal buffer allocation");
    id<MTLBuffer> buf = [device newBufferWithLength:bytes options:options];
    check(buf != nil);
    if (label)
        buf.label = label;
    if (data)
        std::memcpy(buf.contents, data, bytes);
    return buf;
}

id<MTLTexture> makeTexture3D(id<MTLDevice> device, NSString *label, unsigned w, unsigned h,
                             unsigned d, MTLPixelFormat format, MTLStorageMode storage) {
    auto desc = [MTLTextureDescriptor new];
    desc.textureType = MTLTextureType3D;
    desc.pixelFormat = format;
    desc.width = w;
    desc.height = h;
    desc.depth = d;
    desc.storageMode = storage;
    desc.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    id<MTLTexture> tex = [device newTextureWithDescriptor:desc];
    check(tex != nil);
    if (label)
        tex.label = label;
    return tex;
}

id<MTLCommandBuffer> commit(id<MTLCommandBuffer> cmd, id<MTLComputeCommandEncoder> enc) {
    [enc endEncoding];
    [cmd commit];
    return cmd;
}

void wait(id<MTLCommandBuffer> cmd) {
    if (!cmd)
        return;
    [cmd waitUntilCompleted];
    check(cmd.status == MTLCommandBufferStatusCompleted, cmd.error);
}

void submit(id<MTLCommandBuffer> cmd, id<MTLComputeCommandEncoder> enc) {
    wait(commit(cmd, enc));
}

PipelineCache::PipelineCache(id<MTLDevice> dev) : device(dev), cache() {}

id<MTLComputePipelineState> PipelineCache::get(id<MTLLibrary> lib, NSString *name) {
    auto key = std::make_tuple((__bridge const void *)lib, std::string(name.UTF8String), -1);
    auto it = cache.find(key);
    if (it != cache.end())
        return it->second;
    NSError *error = nil;
    id<MTLFunction> fn = [lib newFunctionWithName:name];
    check(fn != nil);
    id<MTLComputePipelineState> pipe = [device newComputePipelineStateWithFunction:fn error:&error];
    check(pipe != nil, error);
    cache.emplace(std::move(key), pipe);
    return pipe;
}

id<MTLComputePipelineState> PipelineCache::get(id<MTLLibrary> lib, NSString *name, bool extraSky) {
    auto key = std::make_tuple((__bridge const void *)lib, std::string(name.UTF8String),
                               extraSky ? 1 : 0);
    auto it = cache.find(key);
    if (it != cache.end())
        return it->second;
    MTLFunctionConstantValues *constants = [MTLFunctionConstantValues new];
    [constants setConstantValue:&extraSky type:MTLDataTypeBool atIndex:0];
    NSError *error = nil;
    id<MTLFunction> fn = [lib newFunctionWithName:name constantValues:constants error:&error];
    check(fn != nil);
    id<MTLComputePipelineState> pipe = [device newComputePipelineStateWithFunction:fn error:&error];
    check(pipe != nil, error);
    cache.emplace(std::move(key), pipe);
    return pipe;
}

} // namespace cloud::metal
