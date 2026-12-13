#import "Compute.hpp"
#include "Volume.hpp"
#include <filesystem>
#include <iostream>
#include <cmath>
#include <simd/simd.h>

#ifdef MODEL_VDB
void saveModel(const Volume &,const char *);
#endif

struct Layout { simd_uint4 dims; simd_float4 origin; };
static std::vector<simd_float4> loadPoints(const char *path) {
    NSData *data=[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:path]];
    id rows=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
    if(![rows isKindOfClass:[NSArray class]] || ![rows count] || [rows count]>10000)
        throw std::runtime_error("expected a JSON array of point records");
    std::vector<simd_float4> pts;
    for(NSArray *row in rows) {
        if(![row isKindOfClass:[NSArray class]] || row.count<4)
            throw std::runtime_error("expected [x,y,z,radius]");
        simd_float4 a;
        for(int i=0;i<4;i++) {
            if(![row[i] isKindOfClass:[NSNumber class]]) throw std::runtime_error("invalid point");
            a[i]=[row[i] floatValue];
            if(!std::isfinite(a[i])) throw std::runtime_error("nonfinite point");
        }
        if(a.w>=.15f) pts.push_back(a);
    }
    if(pts.empty()) throw std::runtime_error("all radii below 1.5 voxels");
    return pts;
}
// A bank and four rising clusters define the layout. Child spheres are
// attached inside the parent so three generations share a continuous core.
static std::vector<simd_float4> generatePoints(std::vector<unsigned> *roots=nullptr) {
    uint32_t state=731;
    auto random01=[&](){
        state=1664525u*state+1013904223u;
        return float(state>>8)*(1.f/16777216.f);
    };
    std::vector<simd_float4> pts;
    auto add=[&](float x,float y,float z,float radius) {
        pts.push_back(simd_float4{x,std::max(radius-.5f,y),z,radius});
    };
    for(int i=0;i<11;++i) for(int j=0;j<3;++j) {
        float r=1.45f+.65f*random01();
        add(-13.f+2.77f*i+.65f*random01(),r-.5f,3.f*(j-1)+random01(),r);
    }
    auto tower=[&](simd_float3 root,simd_float3 tip,float r,int count) {
        for(int k=0;k<count;k++) {
            float t=float(k)/(count-1);
            simd_float3 p=root+(tip-root)*t;
            add(p.x+.68f*(random01()-.5f),p.y,p.z+.9f*(random01()-.5f),
                r*(1-.18f*t+.11f*random01()));
        }
    };
    tower(simd_float3{4,2,1},simd_float3{5,10.5f,0},3.35f,5);
    tower(simd_float3{1,2,3},simd_float3{-.85f,6.55f,5.1f},2.6f,4);
    tower(simd_float3{11,2,1},simd_float3{12.5f,5.2f,-1.5f},2.45f,3);
    tower(simd_float3{-9,1.7f,0},simd_float3{-8,4.25f,-1.4f},1.95f,3);
    if(roots) for(unsigned i=0;i<pts.size();++i) roots->push_back(i);
    size_t first=0;
    for(int level=0;level<3;++level) {
        size_t end=pts.size();
        for(size_t i=first;i<end;++i) {
            auto p=pts[i];
            for(int j=0;j<(level==2?1:2);++j) {
                float angle=random01()*6.2831853f;
                float y=1.55f*random01()-.57f;
                float h=std::sqrt(1-y*y);
                float r=p.w*(.43f+.19f*random01());
                float offset=p.w*(.68f+.17f*random01());
                if(roots) roots->push_back((*roots)[i]);
                add(p.x+offset*h*std::cos(angle),p.y+offset*y,p.z+offset*h*std::sin(angle),r);
            }
        }
        first=end;
    }
    return pts;
}

#include "Motion.hpp"
static void animate(Compute &gpu,const std::filesystem::path &dir,int stride,bool simplex,bool local,bool branch) {
    std::vector<unsigned> roots;
    auto base=generatePoints(&roots);
    Layout g={{480,288,256,0},{-21,-5,-11,.1f}};
    size_t count=size_t(g.dims.x)*g.dims.y*g.dims.z;
    auto alloc=[&](size_t bytes) {return [gpu.device newBufferWithLength:bytes options:MTLResourceStorageModeShared];};
    auto points=alloc(1024*16),poses=alloc(1024*sizeof(growth::Transform));
    auto d=alloc(4*count),shape=alloc(4*count),output=alloc(4*count);
    auto desc=[[MTLTextureDescriptor alloc] init];
    desc.textureType=MTLTextureType3D; desc.pixelFormat=MTLPixelFormatRGBA16Float;
    desc.width=g.dims.x/4; desc.height=g.dims.y/4; desc.depth=g.dims.z/4;
    desc.storageMode=MTLStorageModePrivate;
    desc.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite;
    auto rest=[gpu.device newTextureWithDescriptor:desc];
    if(!points||!poses||!d||!shape||!output||!rest) throw std::runtime_error("animation allocation failed");
    auto sdf=gpu.pipeline(@"spheres"),flow=gpu.pipeline(@"restField"),detail=gpu.pipeline(@"movingBillows"),finish=gpu.pipeline(@"combine");
    Volume v={{g.dims.x,g.dims.y,g.dims.z},{-21.05f,-5.05f,-11.05f},{.1f,.1f,.1f},{}};
    for(int frame=0;frame<=60;frame+=stride) { @autoreleasepool {
        auto state=growth::pose(base,roots,frame/60.f,branch);
        simd_float2 controls={local?growth::ease(frame/60.f,0,.56f):0.f,float(base.size())};
        if(state.size()>1024) throw std::runtime_error("too many particles");
        g.dims.w=unsigned(state.size());
        memcpy(poses.contents,state.data(),state.size()*sizeof(state[0]));
        for(unsigned i=0;i<state.size();++i)
            static_cast<simd_float4*>(points.contents)[i]=state[i].current;
        for(unsigned moving=simplex?1:0;moving<2;++moving) {
            auto cmd=[gpu.queue commandBuffer];
            auto run=[&](id<MTLComputePipelineState> pipe,id<MTLBuffer> src,id<MTLBuffer> dst,unsigned mode) {
                auto enc=[cmd computeCommandEncoder];
                [enc setComputePipelineState:pipe];
                [enc setBytes:&g length:sizeof(g) atIndex:0];
                [enc setBuffer:src offset:0 atIndex:1];
                if(dst) [enc setBuffer:dst offset:0 atIndex:2];
                if(pipe==detail || pipe==finish) [enc setBytes:&mode length:4 atIndex:3];
                if(pipe==detail) {
                    [enc setBuffer:poses offset:0 atIndex:4];
                    [enc setBytes:&controls length:sizeof(controls) atIndex:5];
                }
                if(pipe==detail || pipe==flow) [enc setTexture:rest atIndex:0];
                int k=pipe==flow?4:1;
                [enc dispatchThreads:MTLSizeMake(g.dims.x/k,g.dims.y/k,g.dims.z/k) threadsPerThreadgroup:MTLSizeMake(8,4,4)];
                [enc endEncoding];
            };
            if(simplex || !moving) { run(sdf,points,d,0); run(flow,poses,nil,0); }
            run(detail,d,shape,moving);
            run(finish,shape,output,1);
            Compute::finish(cmd);
            float *values=static_cast<float*>(output.contents);
            v.density.assign(values,values+count);
            float peak=0;
            for(float x:v.density) {
                if(!std::isfinite(x)||x<0) throw std::runtime_error("invalid density");
                peak=std::max(x,peak);
            }
            if(!peak) throw std::runtime_error("empty volume");
            std::string name=(moving?"moving-":"fixed-")+std::to_string(frame)+".pfm";
            render(v,(dir/name).c_str(),12);
        }
        std::cout<<frame<<std::endl;
    }}
}

int main(int argc,char **argv) { @autoreleasepool { try {
    if(argc!=3) throw std::runtime_error("usage: cloud_model (points.json|--generate|--animate|--keyframes|--simplex|--simplex-keys|--local|--local-keys|--branch|--branch-keys) OUTPUT_DIRECTORY");
    std::string mode=argv[1];
    std::filesystem::path dir(argv[2]);
    std::filesystem::create_directories(dir);
    bool branch=mode=="--branch" || mode=="--branch-keys";
    bool local=branch || mode=="--local" || mode=="--local-keys";
    bool simplex=local || mode=="--simplex" || mode=="--simplex-keys";
    MTLCompileOptions *options=nil;
    if(simplex) {
        options=[MTLCompileOptions new];
        options.preprocessorMacros=@{@"MODEL_SIMPLEX":@1};
    }
    Compute gpu(@MODEL_SHADER,options);
    if(simplex || mode=="--animate" || mode=="--keyframes") {
        animate(gpu,dir,mode.find("key")!=std::string::npos?15:1,simplex,local,branch);
        return 0;
    }
    auto pts=mode=="--generate"?generatePoints():loadPoints(argv[1]);
    Layout g={{480,224,256,(unsigned)pts.size()},{-21,-5,-11,.1f}};
    size_t count=g.dims.x*g.dims.y*g.dims.z;
    auto points=[gpu.device newBufferWithBytes:pts.data() length:pts.size()*sizeof(simd_float4)
                      options:MTLResourceStorageModeShared];
    auto buffer=[&](){return [gpu.device newBufferWithLength:4*count options:MTLResourceStorageModeShared];};
    auto d=buffer(),shape=buffer(),output=buffer();
    if(!points||!d||!shape||!output) throw std::runtime_error("model allocation failed");
    auto cmd=[gpu.queue commandBuffer];
    auto run=[&](NSString *name,id<MTLBuffer> src,id<MTLBuffer> dst,int wisps=-1) {
        auto e=[cmd computeCommandEncoder];
        [e setComputePipelineState:gpu.pipeline(name)];
        [e setBytes:&g length:sizeof(g) atIndex:0];
        [e setBuffer:src offset:0 atIndex:1];
        [e setBuffer:dst offset:0 atIndex:2];
        if(wisps>=0) [e setBytes:&wisps length:4 atIndex:3];
        [e dispatchThreads:MTLSizeMake(g.dims.x,g.dims.y,g.dims.z) threadsPerThreadgroup:MTLSizeMake(8,4,4)];
        [e endEncoding];
    };
    run(@"spheres",points,d);
    run(@"billows",d,shape);
    Volume v={{g.dims.x,g.dims.y,g.dims.z},{-21.05f,-5.05f,-11.05f},{.1f,.1f,.1f},{}};
    for(int w=0;w<=1;++w) {
        run(@"combine",shape,output,w);
        Compute::finish(cmd);
        auto values=static_cast<float*>(output.contents);
        v.density.assign(values,values+count);
        double mass=0;
        for(float x:v.density) {
            if(!std::isfinite(x) || x<0) throw std::runtime_error("invalid model density");
            mass+=x;
        }
        if(mass==0) throw std::runtime_error("empty model");
        std::cout<<pts.size()<<" particles, integrated density "<<mass*.001<<"\n";
#ifdef MODEL_VDB
        if(w) saveModel(v,(dir/"combined.vdb").c_str());
#endif
        render(v,(dir/(w?"combined.pfm":"billows.pfm")).c_str(),11);
        cmd=[gpu.queue commandBuffer];
    }
    return 0;
} catch(const std::exception &e) { std::cerr<<e.what()<<"\n"; return 1; } } }
