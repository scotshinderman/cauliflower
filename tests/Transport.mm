#include "../src/Compute.hpp"
#include <simd/simd.h>
#include <cmath>
#include <cstdio>
#include <vector>

int main() { @autoreleasepool { try {
    Compute gpu(@RENDER_SHADER);
    auto pipeline=gpu.pipeline(@"probe");
    auto desc=[[MTLTextureDescriptor alloc] init];
    desc.textureType=MTLTextureType3D; desc.pixelFormat=MTLPixelFormatR32Float;
    desc.width=desc.height=desc.depth=8; desc.storageMode=MTLStorageModeShared;
    auto tex=[gpu.device newTextureWithDescriptor:desc];
    simd_float4 rays[]={{-2,5,5,0},{1,0,0,0},{5,5,5,0},{0,0,1,0},
                        {-1,12,2,0},{1,0,0,0},{0,0,5,0},{.6f,.8f,0,0}};
    double lengths[]={10,5,0,12.5};
    auto out=[gpu.device newBufferWithLength:8*sizeof(simd_float4) options:MTLResourceStorageModeShared];
    if (!out || !tex) throw std::runtime_error("allocation failed");
    double worst=0;
    for(float sigma : {0.f,.0001f,.1f}) for(float step : {.13f,2.3f,17.f}) {
        std::vector<float> density(512,sigma/4);
        [tex replaceRegion:MTLRegionMake3D(0,0,0,8,8,8) mipmapLevel:0 slice:0 withBytes:density.data() bytesPerRow:32 bytesPerImage:256];
        simd_float4 settings[]={{0,0,0,0},{10,10,10,0},{step,step*.77f,0,0}};
        auto cmd=[gpu.queue commandBuffer]; auto enc=[cmd computeCommandEncoder];
        [enc setComputePipelineState:pipeline]; [enc setTexture:tex atIndex:0]; [enc setBuffer:out offset:0 atIndex:0];
        [enc setBytes:settings length:sizeof(settings) atIndex:1]; [enc setBytes:rays length:sizeof(rays) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(4,1,1) threadsPerThreadgroup:MTLSizeMake(4,1,1)];
        [enc endEncoding]; Compute::finish(cmd);
        auto data=(simd_float4*)out.contents;
        for(int i=0;i<4;++i) {
            double tau=sigma*lengths[i];
            double e=std::max(std::abs(data[2*i].w+std::expm1(-tau)),std::abs(data[2*i+1].x-tau));
            if (!(e<1e-5)) throw std::runtime_error("slab mismatch");
            worst=std::max(worst,e);
        }
    }
    printf("36 ray cases: maximum absolute opacity or sun optical-depth error %.8g\n",worst);
    return 0;
} catch(const std::exception &e) { fprintf(stderr,"%s\n",e.what()); return 1; } } }
