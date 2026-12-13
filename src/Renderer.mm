#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <simd/simd.h>
#include "Volume.hpp"
#include <fstream>
#include <cmath>
#include <iostream>
#include <stdexcept>

void render(const Volume &v,const char *output, int view,float crownHeight,bool scattering) {
    auto device=MTLCreateSystemDefaultDevice();
    if (!device) throw std::runtime_error("no Metal device");
    NSError *error=nil;
    auto source=[NSString stringWithContentsOfFile:@RENDER_SHADER encoding:NSUTF8StringEncoding error:&error];
    if (!source) throw std::runtime_error(error.localizedDescription.UTF8String);
    auto lib=[device newLibraryWithSource:source options:nil error:&error];
    if (!lib) throw std::runtime_error(error.localizedDescription.UTF8String);
    auto pipe=[device newComputePipelineStateWithFunction:[lib newFunctionWithName:(scattering ? @"renderDiffuse" : @"render")] error:&error];
    if (!pipe) throw std::runtime_error(error.localizedDescription.UTF8String);
    auto desc=[[MTLTextureDescriptor alloc] init];
    desc.textureType=MTLTextureType3D; desc.pixelFormat=MTLPixelFormatR32Float;
    desc.width=v.n[0]; desc.height=v.n[1]; desc.depth=v.n[2];
    desc.storageMode=MTLStorageModeShared; desc.usage=MTLTextureUsageShaderRead;
    auto volume=[device newTextureWithDescriptor:desc];
    if (!volume) throw std::runtime_error("density allocation failed");
    [volume replaceRegion:MTLRegionMake3D(0,0,0,desc.width,desc.height,desc.depth) mipmapLevel:0 slice:0
                withBytes:v.density.data() bytesPerRow:4*desc.width bytesPerImage:4*desc.width*desc.height];
    simd_uint2 size={view==12?960u:(view==11?640u:666u),view==12?540u:360u};
    auto pixels=[device newBufferWithLength:sizeof(simd_float4)*size.x*size.y options:MTLResourceStorageModeShared];
    simd_float4 settings[3]={};
    for(int i=0;i<3;++i) { settings[0][i]=v.corner[i]; settings[1][i]=v.spacing[i]*v.n[i]; }
    float step=std::min({v.spacing[0],v.spacing[1],v.spacing[2]});
    settings[2]={step*.5f,step,float(view),crownHeight};
    auto queue=[device newCommandQueue];
    auto cmd=[queue commandBuffer];
    id<MTLTexture> diffuse=volume;
    if(scattering) {
        if(v.n[0]!=v.n[1] || v.n[0]!=v.n[2] || v.spacing[0]!=v.spacing[1] || v.spacing[0]!=v.spacing[2])
            throw std::runtime_error("scattering study requires a cubic grid");
        settings[0].w=1;
        desc.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite;
        desc.storageMode=MTLStorageModePrivate;
        diffuse=[device newTextureWithDescriptor:desc];
        auto count=desc.width*desc.height*desc.depth;
        auto optics=[device newBufferWithLength:count*8 options:MTLResourceStorageModePrivate];
        auto sourceTerm=[device newBufferWithLength:count*4 options:MTLResourceStorageModePrivate];
        auto mean=[device newBufferWithLength:count*4 options:MTLResourceStorageModePrivate];
        if(!diffuse || !optics || !sourceTerm || !mean) throw std::runtime_error("scattering allocation failed");
        auto pipeline=[&](NSString *name) {
            NSError *err=nil;
            auto state=[device newComputePipelineStateWithFunction:[lib newFunctionWithName:name] error:&err];
            if(!state) throw std::runtime_error(err.localizedDescription.UTF8String);
            return state;
        };
        auto beam=pipeline(@"beam"),sweep=pipeline(@"sweep"),scatter=pipeline(@"scatter");
        auto grid=MTLSizeMake(desc.width,desc.height,desc.depth);
        auto block=MTLSizeMake(8,4,4);
        auto pass=[cmd computeCommandEncoder];
        [pass setComputePipelineState:beam];
        [pass setTexture:volume atIndex:0];
        [pass setBuffer:optics offset:0 atIndex:0];
        [pass setBuffer:sourceTerm offset:0 atIndex:1];
        [pass setBytes:settings length:sizeof(settings) atIndex:2];
        [pass dispatchThreads:grid threadsPerThreadgroup:block];
        [pass endEncoding];
        for(int order=0;order<12;++order) {
            for(unsigned direction=0;direction<14;++direction) {
                simd_uint4 params={v.n[0],v.n[1],v.n[2],direction};
                auto lines=MTLSizeMake(params[(direction+1)%3],params[(direction+2)%3],1);
                if(direction>=6) lines=MTLSizeMake(v.n[0],3*v.n[0],1);
                pass=[cmd computeCommandEncoder];
                [pass setComputePipelineState:sweep];
                [pass setBuffer:optics offset:0 atIndex:0];
                [pass setBuffer:sourceTerm offset:0 atIndex:1];
                [pass setBuffer:mean offset:0 atIndex:2];
                [pass setBytes:&params length:sizeof(params) atIndex:3];
                [pass dispatchThreads:lines threadsPerThreadgroup:MTLSizeMake(8,8,1)];
                [pass endEncoding];
            }
            pass=[cmd computeCommandEncoder];
            [pass setComputePipelineState:scatter];
            [pass setBuffer:optics offset:0 atIndex:0];
            [pass setBuffer:sourceTerm offset:0 atIndex:1];
            [pass setBuffer:mean offset:0 atIndex:2];
            [pass setTexture:diffuse atIndex:0];
            [pass dispatchThreads:grid threadsPerThreadgroup:block];
            [pass endEncoding];
        }
    }
    auto enc=[cmd computeCommandEncoder];
    if(scattering) [enc setTexture:diffuse atIndex:1];
    if (!enc || !pixels) throw std::runtime_error("render resources unavailable");
    [enc setComputePipelineState:pipe]; [enc setTexture:volume atIndex:0]; [enc setBuffer:pixels offset:0 atIndex:0];
    [enc setBytes:settings length:sizeof(settings) atIndex:1]; [enc setBytes:&size length:sizeof(size) atIndex:2];
    [enc dispatchThreadgroups:MTLSizeMake((size.x+7)/8,(size.y+7)/8,1) threadsPerThreadgroup:MTLSizeMake(8,8,1)];
    [enc endEncoding]; [cmd commit]; [cmd waitUntilCompleted];
    if(cmd.status!=MTLCommandBufferStatusCompleted) throw std::runtime_error(cmd.error.localizedDescription.UTF8String);
    std::ofstream hdr(output,std::ios::binary),preview(std::string(output)+".ppm",std::ios::binary);
    hdr<<"PF\n"<<size.x<<" "<<size.y<<"\n-1.0\n"; preview<<"P6\n"<<size.x<<" "<<size.y<<"\n255\n";
    auto data=static_cast<const simd_float4 *>(pixels.contents);
    float peakOpacity=0;
    for(unsigned y=0;y<size.y;++y) for(unsigned x=0;x<size.x;++x) {
        auto c=data[x+y*size.x], flipped=data[x+(size.y-1-y)*size.x];
        peakOpacity=std::max(peakOpacity,c.w);
        for(int k=0;k<3;++k) {
            if(!std::isfinite(c[k]) || c[k]<0) throw std::runtime_error("invalid output radiance");
            float f=flipped[k]; hdr.write(reinterpret_cast<const char*>(&f),4);
            float linear=c[k]*2.2f;
            float srgb=linear<=.0031308f?12.92f*linear:1.055f*std::pow(linear,1/2.4f)-.055f;
            preview.put(char(std::lround(255*std::clamp(srgb,0.f,1.f))));
        }
    }
    hdr.close(); preview.close();
    if(!hdr || !preview) throw std::runtime_error("output write failed");
    std::cout<<v.n[0]<<" x "<<v.n[1]<<" x "<<v.n[2]<<", peak opacity "<<peakOpacity<<"\n";
}
