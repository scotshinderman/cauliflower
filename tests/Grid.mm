#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <simd/simd.h>
#include <cstdio>

int main() { @autoreleasepool {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (!device) { fprintf(stderr,"No Metal device available\n"); return 1; }
    NSError *error = nil;
    NSString *source = [NSString stringWithContentsOfFile:@GRID_SHADER encoding:NSUTF8StringEncoding error:&error];
    if (!source) { NSLog(@"%@", error); return 1; }
    auto lib = [device newLibraryWithSource:source options:nil error:&error];
    if (!lib) { NSLog(@"%@",error); return 1; }
    auto pipeline = [device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"coordinates"] error:&error];
    if (!pipeline) { NSLog(@"%@",error); return 1; }
    auto queue = [device newCommandQueue];
    printf("%s, maxBuffer=%lu workingSet=%llu bytes\n",device.name.UTF8String,
           (unsigned long)device.maxBufferLength,(unsigned long long)device.recommendedMaxWorkingSetSize);
    for (unsigned axis=0; axis<4; ++axis) {
        simd_uint4 n = {13u+(axis==0), 9u+(axis==1), 5u+(axis==2), axis};
        simd_float4 spacing = {2,3,5,0};
        size_t bytes = n.x*n.y*n.z*sizeof(simd_float4);
        auto gpu = [device newBufferWithLength:bytes options:MTLResourceStorageModePrivate];
        auto staging = [device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        if (!gpu || !staging || !queue) return 1;
        auto cmd = [queue commandBuffer];
        auto enc = [cmd computeCommandEncoder];
        [enc setComputePipelineState:pipeline];
        [enc setBytes:&n length:sizeof(n) atIndex:0];
        [enc setBytes:&spacing length:sizeof(spacing) atIndex:1];
        [enc setBuffer:gpu offset:0 atIndex:2];
        [enc dispatchThreadgroups:MTLSizeMake((n.x+3)/4,(n.y+3)/4,(n.z+3)/4)
            threadsPerThreadgroup:MTLSizeMake(4,4,4)];
        [enc endEncoding];
        auto blit = [cmd blitCommandEncoder];
        [blit copyFromBuffer:gpu sourceOffset:0 toBuffer:staging destinationOffset:0 size:bytes];
        [blit endEncoding]; [cmd commit]; [cmd waitUntilCompleted];
        if (cmd.status != MTLCommandBufferStatusCompleted) { NSLog(@"%@",cmd.error); return 1; }
        auto data = static_cast<const simd_float4 *>(staging.contents);
        for (unsigned k=0;k<n.z;++k) for (unsigned j=0;j<n.y;++j) for (unsigned i=0;i<n.x;++i) {
            simd_float4 expected = {2*i+(axis==0?0.f:1.f),3*j+(axis==1?0.f:1.5f),
                                    5*k+(axis==2?0.f:2.5f),1};
            if (simd_any(*data++ != expected)) { fprintf(stderr,"coordinate mismatch\n"); return 1; }
        }
        printf("layout %u: %zu private + %zu staging bytes verified\n",axis,bytes,bytes);
    }
    return 0;
} }
