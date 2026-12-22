#pragma once
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdexcept>
#include <string>

struct Compute {
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<MTLLibrary> library;
    explicit Compute(NSString *path,MTLCompileOptions *options=nil) {
        connect();
        NSError *error=nil;
        auto source=[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error];
        if (!source) throw std::runtime_error(error.localizedDescription.UTF8String);
        library=[device newLibraryWithSource:source options:options error:&error];
        if (!library) throw std::runtime_error(error.localizedDescription.UTF8String);
    }
    explicit Compute(NSURL *url) {
        connect();
        if (!url) throw std::runtime_error("Metal library URL unavailable");
        NSError *error=nil;
        library=[device newLibraryWithURL:url error:&error];
        if (!library) throw std::runtime_error(error.localizedDescription.UTF8String);
    }
    id<MTLComputePipelineState> pipeline(NSString *name) {
        NSError *error=nil;
        // Metal aborts on a nil function, so report a missing kernel by name.
        id<MTLFunction> function=[library newFunctionWithName:name];
        if (!function) throw std::runtime_error("Missing Metal kernel "+std::string(name.UTF8String));
        auto p=[device newComputePipelineStateWithFunction:function error:&error];
        if (!p) throw std::runtime_error(error.localizedDescription.UTF8String);
        return p;
    }
    static void finish(id<MTLCommandBuffer> cmd) {
        [cmd commit]; [cmd waitUntilCompleted];
        if (cmd.status!=MTLCommandBufferStatusCompleted) throw std::runtime_error(cmd.error.localizedDescription.UTF8String);
    }

private:
    void connect() {
        device=MTLCreateSystemDefaultDevice();
        if (!device) throw std::runtime_error("Metal device unavailable");
        queue=[device newCommandQueue];
        if (!queue) throw std::runtime_error("Metal command queue unavailable");
    }
};
