#import "Compute.hpp"
#include "Volume.hpp"
#include "Shoulder.hpp"
#include <memory>
#include <simd/simd.h>
#include <filesystem>
#include <iostream>

struct Params { simd_uint4 dims; simd_float4 controls; simd_uint4 animation; };

int main(int argc,char **argv) { @autoreleasepool { try {
    bool independent=argc==3 && std::string(argv[2])=="--independent";
    bool unforced=argc==3 && std::string(argv[2])=="--unforced";
    std::string mode=argc==3?argv[2]:"";
    int pulse=mode=="--stagger8"?1:mode=="--together8"?2:mode=="--split8"?3:0;
    bool fine=pulse || mode=="--limited8";
    bool seeded=mode=="--seeded16";
    bool limited=seeded || fine || mode=="--limited16";
    bool study=limited || mode=="--baseline16";
    bool moist=study || mode=="--moist";
    bool feedback=moist || unforced || (argc==3 && std::string(argv[2])=="--feedback");
    bool flow=argc==3 && std::string(argv[2])=="--flow";
    bool tips=argc==3 && std::string(argv[2])=="--tips";
    bool valley=tips || (argc==3 && std::string(argv[2])=="--valley");
    bool nested=feedback || flow || valley || (argc==3 && std::string(argv[2])=="--nested");
    if(argc!=2 && !independent && !nested) throw std::runtime_error("usage: cumulo OUTPUT_DIRECTORY [--independent|--nested|--valley|--tips|--flow|--feedback|--unforced|--moist|--baseline16|--limited16|--limited8|--seeded16|--stagger8|--together8|--split8]");
    std::filesystem::path dest(argv[1]);
    std::filesystem::create_directories(dest);
    Compute gpu(@CUMULO_SHADER);
    auto base=gpu.pipeline(@"base"), displace=gpu.pipeline(@"displace");
    auto locate=gpu.pipeline(@"locateRim"), swell=gpu.pipeline(@"swell");
    auto locateValley=gpu.pipeline(@"locateValley"), curl=gpu.pipeline(@"curlValley");
    auto growTips=gpu.pipeline(@"growTips"), tipDistance=gpu.pipeline(@"tipDistance");
    auto feedbackRender=gpu.pipeline(@"feedbackRender");
    auto transport=gpu.pipeline(@"transportShoulder");
    auto anchor=[gpu.device newBufferWithLength:sizeof(simd_float4) options:MTLResourceStorageModePrivate];
    auto distance=gpu.pipeline(@"redistance"), density=gpu.pipeline(@"density");
    constexpr unsigned nx=256,ny=200,nz=216;
    size_t count=size_t(nx)*ny*nz;
    id<MTLBuffer> fields[3];
    for(auto &field:fields) field=[gpu.device newBufferWithLength:count*sizeof(simd_float2) options:MTLResourceStorageModePrivate];
    id<MTLBuffer> initial=nil;
    std::unique_ptr<Shoulder> shoulder;
    if(feedback) shoulder=std::make_unique<Shoulder>(dest,unforced ? 0.f : .155f,moist,limited,fine?192:96,study,seeded,pulse);
    if(flow || feedback) {
        initial=[gpu.device newBufferWithLength:count*sizeof(simd_float2) options:MTLResourceStorageModeShared];
        if(!initial) throw std::runtime_error("shoulder allocation failed");
    }
    auto out=[gpu.device newBufferWithLength:count*sizeof(float) options:MTLResourceStorageModeShared];
    if(!anchor || !out || !fields[0] || !fields[1] || !fields[2]) throw std::runtime_error("volume allocation failed");
    Volume volume={{nx,ny,nz},{0,0,0},{8,8,8},{}};
    int last=study?30:24;
    for(int frame=0;frame<=(pulse?18:last);++frame) { @autoreleasepool {
        float t=float(frame)/last;
        Params s={{nx,ny,nz,0},{8,t*t*(3-2*t),0,0},{nested?2u:unsigned(independent),unsigned(tips || flow || feedback),0,0}};
        if(study) s.controls.y=t;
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
        if(!pulse || !frame) {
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
            if((flow || feedback) && frame==0) {
                auto copy=[cmd blitCommandEncoder];
                [copy copyFromBuffer:fields[0] sourceOffset:0 toBuffer:initial destinationOffset:0 size:initial.length];
                [copy endEncoding];
            }
        }
        if(feedback) {
            Compute::finish(cmd);
            cmd=[gpu.queue commandBuffer];
            shoulder->advance(initial,frame,s.controls.y);
            if(study) {
                std::ofstream file(dest/("liquid-"+std::to_string(frame)+".f32"),std::ios::binary);
                file.write(static_cast<const char*>(shoulder->liquid.contents),shoulder->liquid.length);
                file.close();
                if(!file) throw std::runtime_error("liquid output failed");
            }
            if(pulse) continue;
            if(frame>0) {
                s.animation.z=frame;
                s.animation.w=study?2u:unsigned(moist);
                dispatch(feedbackRender,{initial,fields[0],fields[1],shoulder->history});
                std::swap(fields[0],fields[1]);
            }
        }
        if(flow && frame>0) {
            dispatch(transport,{initial,fields[0],fields[1]});
            std::swap(fields[0],fields[1]);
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
    }}
    return 0;
} catch(const std::exception &e) { std::cerr<<e.what()<<"\n";return 1; } } }
