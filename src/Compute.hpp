#pragma once
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdexcept>

struct Compute {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLLibrary> library;
    explicit Compute(NSString *path,MTLCompileOptions *options=nil) {
        if (!queue) throw std::runtime_error("Metal device unavailable");
        NSError *error=nil;
        auto source=[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error];
        if (!source) throw std::runtime_error(error.localizedDescription.UTF8String);
        library=[device newLibraryWithSource:source options:options error:&error];
        if (!library) throw std::runtime_error(error.localizedDescription.UTF8String);
    }
    explicit Compute(NSURL *url) {
        if (!queue) throw std::runtime_error("Metal device unavailable");
        if (!url) throw std::runtime_error("Metal library URL unavailable");
        NSError *error=nil;
        library=[device newLibraryWithURL:url error:&error];
        if (!library) throw std::runtime_error(error.localizedDescription.UTF8String);
    }
    id<MTLComputePipelineState> pipeline(NSString *name) {
        NSError *error=nil;
        auto p=[device newComputePipelineStateWithFunction:[library newFunctionWithName:name] error:&error];
        if (!p) throw std::runtime_error(error.localizedDescription.UTF8String);
        return p;
    }
    static void finish(id<MTLCommandBuffer> cmd) {
        [cmd commit]; [cmd waitUntilCompleted];
        if (cmd.status!=MTLCommandBufferStatusCompleted) throw std::runtime_error(cmd.error.localizedDescription.UTF8String);
    }
};
