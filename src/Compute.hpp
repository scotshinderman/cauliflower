#pragma once
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

struct Compute {
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<MTLLibrary> library;

    // Uses the app's own default.metallib.
    Compute();
    id<MTLComputePipelineState> pipeline(NSString *name, MTLFunctionConstantValues *constants = nil);
    // Commits, waits and throws if the GPU reported a failure.
    static void finish(id<MTLCommandBuffer> cmd);
};
