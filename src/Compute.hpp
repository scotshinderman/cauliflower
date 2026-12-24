#pragma once
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdexcept>
#include <string>

struct Compute {
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<MTLLibrary> library;
    // Uses the app's own default.metallib.
    Compute() {
        device=MTLCreateSystemDefaultDevice();
        if (!device) throw std::runtime_error("Metal device unavailable");
        queue=[device newCommandQueue];
        if (!queue) throw std::runtime_error("Metal command queue unavailable");
        library=[device newDefaultLibrary];
        if (!library) throw std::runtime_error("The app has no default.metallib");
    }
    id<MTLComputePipelineState> pipeline(NSString *name,MTLFunctionConstantValues *constants=nil) {
        NSError *error=nil;
        // Metal aborts on a nil function, so report a missing kernel by name.
        id<MTLFunction> function=[library newFunctionWithName:name
                                               constantValues:constants ?: [MTLFunctionConstantValues new]
                                                        error:&error];
        if (!function) throw std::runtime_error("Missing Metal kernel "+std::string(name.UTF8String));
        auto p=[device newComputePipelineStateWithFunction:function error:&error];
        if (!p) throw std::runtime_error(error.localizedDescription.UTF8String);
        return p;
    }
    static void finish(id<MTLCommandBuffer> cmd) {
        [cmd commit]; [cmd waitUntilCompleted];
        if (cmd.status!=MTLCommandBufferStatusCompleted) throw std::runtime_error(cmd.error.localizedDescription.UTF8String);
    }
};
