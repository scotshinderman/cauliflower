#import "Compute.hpp"
#include <stdexcept>
#include <string>

Compute::Compute() {
    device=MTLCreateSystemDefaultDevice();
    if (!device) throw std::runtime_error("Metal device unavailable");
    queue=[device newCommandQueue];
    if (!queue) throw std::runtime_error("Metal command queue unavailable");
    library=[device newDefaultLibrary];
    if (!library) throw std::runtime_error("The app has no default.metallib");
}

id<MTLComputePipelineState> Compute::pipeline(NSString *name,MTLFunctionConstantValues *constants) {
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

void Compute::finish(id<MTLCommandBuffer> cmd) {
    [cmd commit]; [cmd waitUntilCompleted];
    if (cmd.status!=MTLCommandBufferStatusCompleted) throw std::runtime_error(cmd.error.localizedDescription.UTF8String);
}
