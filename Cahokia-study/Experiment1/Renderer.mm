#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <simd/simd.h>
#include "Volume.hpp"
#include <fstream>
#include <cmath>
#include <iostream>
#include <stdexcept>

void render(Volume &v,const char *output) {
    auto device=MTLCreateSystemDefaultDevice();
    if (!device) throw std::runtime_error("no Metal device");
    NSError *error=nil;
    auto source=[NSString stringWithContentsOfFile:@RENDER_SHADER encoding:NSUTF8StringEncoding error:&error];
    if (!source) throw std::runtime_error(error.localizedDescription.UTF8String);
    auto lib=[device newLibraryWithSource:source options:nil error:&error];
    if (!lib) throw std::runtime_error(error.localizedDescription.UTF8String);
    auto pipe=[device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"render"] error:&error];
    if (!pipe) throw std::runtime_error(error.localizedDescription.UTF8String);
    auto desc=[[MTLTextureDescriptor alloc] init];
    desc.textureType=MTLTextureType3D; desc.pixelFormat=MTLPixelFormatR32Float;
    desc.width=v.n[0]; desc.height=v.n[1]; desc.depth=v.n[2];
    desc.storageMode=MTLStorageModeShared; desc.usage=MTLTextureUsageShaderRead;
    auto volume=[device newTextureWithDescriptor:desc];
    if (!volume) throw std::runtime_error("density allocation failed");
    [volume replaceRegion:MTLRegionMake3D(0,0,0,desc.width,desc.height,desc.depth) mipmapLevel:0 slice:0
                withBytes:v.density.data() bytesPerRow:4*desc.width bytesPerImage:4*desc.width*desc.height];
    if(v.n[0]!=800 || v.n[1]!=500 || v.n[2]!=719) throw std::runtime_error("use assembly.txt and .48 spacing");
    std::vector<float>().swap(v.density);
    // 125 extra vertical cells add 60 units of sky with no camera rescaling.
    desc.height=625;
    desc.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite;
    auto target=[device newTextureWithDescriptor:desc];
    desc.width=201; desc.height=158; desc.depth=181; desc.pixelFormat=MTLPixelFormatRGBA16Float;
    auto field=[device newTextureWithDescriptor:desc];
    auto flow=[device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"flow"] error:&error];
    auto warp=[device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"warp"] error:&error];
    if(!flow || !warp || !target || !field) throw std::runtime_error("motion resources unavailable");
    simd_uint2 size={1024,800};
    auto pixels=[device newBufferWithLength:sizeof(simd_float4)*size.x*size.y options:MTLResourceStorageModeShared];
    simd_float4 settings[3]={};
    for(int i=0;i<3;++i) { settings[0][i]=v.corner[i]; settings[1][i]=v.spacing[i]*v.n[i]; }
    settings[1].y=300;
    settings[2]={.24f,.48f,0,0};
    auto queue=[device newCommandQueue];
    int stride=getenv("STRIDE")?atoi(getenv("STRIDE")):1;
    if(stride<1)throw std::runtime_error("invalid stride");
    int first=getenv("FIRST")?atoi(getenv("FIRST")):0;
    for(int frame=first;frame<=144;frame+=stride) @autoreleasepool {
        float time=frame/144.f;
        auto cmd=[queue commandBuffer];
        auto enc=[cmd computeCommandEncoder];
        if (!enc || !pixels) throw std::runtime_error("render resources unavailable");
        [enc setComputePipelineState:flow]; [enc setTexture:field atIndex:0];
        [enc setBytes:&time length:sizeof(time) atIndex:0];
        [enc dispatchThreads:MTLSizeMake(201,158,181) threadsPerThreadgroup:MTLSizeMake(8,4,4)];
        [enc setComputePipelineState:warp]; [enc setTexture:volume atIndex:0];
        [enc setTexture:field atIndex:1]; [enc setTexture:target atIndex:2];
        [enc dispatchThreads:MTLSizeMake(800,625,719) threadsPerThreadgroup:MTLSizeMake(8,4,4)];
        // Keep each command short enough for the desktop compositor to run.
        double seconds=0;
        auto finish=[&]{
            [enc endEncoding]; [cmd commit]; [cmd waitUntilCompleted];
            if(cmd.status!=MTLCommandBufferStatusCompleted) throw std::runtime_error(cmd.error.localizedDescription.UTF8String);
            seconds+=cmd.GPUEndTime-cmd.GPUStartTime;
        };
        finish();
        for(unsigned x=0;x<size.x;x+=32) {
            cmd=[queue commandBuffer];
            enc=[cmd computeCommandEncoder];
            [enc setComputePipelineState:pipe]; [enc setTexture:target atIndex:0]; [enc setBuffer:pixels offset:0 atIndex:0];
            [enc setBytes:settings length:sizeof(settings) atIndex:1]; [enc setBytes:&size length:sizeof(size) atIndex:2];
            [enc setBytes:&x length:sizeof(x) atIndex:3];
            [enc dispatchThreads:MTLSizeMake(32,size.y,1) threadsPerThreadgroup:MTLSizeMake(8,8,1)];
            finish();
        }
        char file[1024]; snprintf(file,sizeof(file),"%s/%04d.ppm",output,frame);
        std::ofstream preview(file,std::ios::binary);
        preview<<"P6\n"<<size.x<<" "<<size.y<<"\n255\n";
        auto data=static_cast<const simd_float4 *>(pixels.contents);
        for(unsigned i=0;i<size.x*size.y;i++) for(int k=0;k<3;++k) {
            float linear=data[i][k]*2.2f;
            if(!std::isfinite(linear) || linear<0)throw std::runtime_error("invalid radiance");
            float srgb=linear<=.0031308f?12.92f*linear:1.055f*std::pow(linear,1/2.4f)-.055f;
            preview.put(char(std::lround(255*std::clamp(srgb,0.f,1.f))));
        }
        preview.close();
        if(!preview)throw std::runtime_error("output write failed");
        std::cerr<<frame<<" "<<seconds<<"s\n";
    }
}
