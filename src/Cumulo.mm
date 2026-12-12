#import "Compute.hpp"
#include "Volume.hpp"
#include <simd/simd.h>
#include <filesystem>
#include <iostream>

struct Params { simd_uint4 dims; simd_float4 controls; simd_uint4 animation; };

int main(int argc,char **argv) { @autoreleasepool { try {
    bool independent=argc==3 && std::string(argv[2])=="--independent";
    bool tips=argc==3 && std::string(argv[2])=="--tips";
    bool valley=tips || (argc==3 && std::string(argv[2])=="--valley");
    bool nested=valley || (argc==3 && std::string(argv[2])=="--nested");
    if(argc!=2 && !independent && !nested) throw std::runtime_error("usage: cumulo OUTPUT_DIRECTORY [--independent|--nested|--valley|--tips]");
    std::filesystem::path dest(argv[1]);
    std::filesystem::create_directories(dest);
    Compute gpu(@CUMULO_SHADER);
    auto base=gpu.pipeline(@"base"), displace=gpu.pipeline(@"displace");
    auto locate=gpu.pipeline(@"locateRim"), swell=gpu.pipeline(@"swell");
    auto locateValley=gpu.pipeline(@"locateValley"), curl=gpu.pipeline(@"curlValley");
    auto growTips=gpu.pipeline(@"growTips"), tipDistance=gpu.pipeline(@"tipDistance");
    auto anchor=[gpu.device newBufferWithLength:sizeof(simd_float4) options:MTLResourceStorageModePrivate];
    auto distance=gpu.pipeline(@"redistance"), density=gpu.pipeline(@"density");
    constexpr unsigned nx=256,ny=200,nz=216;
    size_t count=size_t(nx)*ny*nz;
    id<MTLBuffer> fields[3];
    for(auto &field:fields) field=[gpu.device newBufferWithLength:count*sizeof(simd_float2) options:MTLResourceStorageModePrivate];
    auto out=[gpu.device newBufferWithLength:count*sizeof(float) options:MTLResourceStorageModeShared];
    if(!anchor || !out || !fields[0] || !fields[1] || !fields[2]) throw std::runtime_error("volume allocation failed");
    Volume volume={{nx,ny,nz},{0,0,0},{8,8,8},{}};
    for(int frame=0;frame<=24;++frame) {
        float t=frame/24.f;
        Params s={{nx,ny,nz,0},{8,t*t*(3-2*t),0,0},{nested?2u:unsigned(independent),unsigned(tips),0,0}};
        auto cmd=[gpu.queue commandBuffer];
        auto dispatch=[&](id<MTLComputePipelineState> pipe,std::initializer_list<id<MTLBuffer>> args, bool single=false) {
            auto enc=[cmd computeCommandEncoder]; [enc setComputePipelineState:pipe];
            unsigned slot=0;
            for(auto buffer:args) [enc setBuffer:buffer offset:0 atIndex:slot++];
            [enc setBytes:&s length:sizeof(s) atIndex:slot];
            if(single) [enc dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
            else [enc dispatchThreads:MTLSizeMake(nx,ny,nz) threadsPerThreadgroup:MTLSizeMake(8,4,4)];
            [enc endEncoding];
        };
        auto save=[&](int field,const std::string &name) {
            dispatch(density,{fields[field],out});
            Compute::finish(cmd);
            float *values=(float*)out.contents;
            volume.density.assign(values,values+count);
            render(volume,(dest/(name+".pfm")).c_str(),8,890);
            cmd=[gpu.queue commandBuffer];
        };
        dispatch(base,{fields[0]});
        if(frame==12) save(0,"base");
        float wavelengths[]={310,135,56,34}, amplitudes[]={170,88,45,22};
        for(int layer=0;layer<(nested && frame>0 ? 4 : 3);++layer) {
            s.dims.w=layer+1; s.controls.z=wavelengths[layer]; s.controls.w=amplitudes[layer];
            if((independent || nested) && layer==1) {
                dispatch(locate,{fields[0],anchor},true);
                if(nested && frame>0) {
                    dispatch(swell,{fields[0],fields[1],anchor});
                    std::swap(fields[0],fields[1]);
                }
            }
            dispatch(displace,{fields[0],fields[2],anchor});
            if(layer==3) {
                std::swap(fields[0],fields[2]);
                break;
            }
            dispatch(distance,{fields[2],fields[1],fields[2]});
            for(int iter=1;iter<8;++iter)
                dispatch(distance,{fields[iter%2],fields[1-iter%2],fields[2]});
            if(frame==12) save(0,"layer-"+std::to_string(layer+1));
        }
        if(valley && frame>0) {
            dispatch(locateValley,{fields[0],anchor},true);
            dispatch(curl,{fields[0],fields[1],anchor});
            if(tips) {
                dispatch(growTips,{fields[1],fields[0],anchor});
                dispatch(tipDistance,{fields[0],fields[1],anchor});
            }
            std::swap(fields[0],fields[1]);
        }
        s.dims.w=nested?5:4; save(0,"frame-"+std::to_string(frame));
    }
    return 0;
} catch(const std::exception &e) { std::cerr<<e.what()<<"\n";return 1; } } }
