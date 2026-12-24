#import "engine.hpp"
#include "LightingSettings.h"
#include <cmath>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iostream>
namespace fs = std::filesystem;
using namespace std;

void readBuffer(fs::path file, Buf b) {
    if (!b || fs::file_size(file)!=b.length || !ifstream(file,ios::binary).read((char*)b.contents,b.length))
        throw runtime_error("bad buffer "+file.string());
}
struct Minute:Engine {
    static constexpr int W=592,D=320;
    Buf a,m1,a1,b,rz,params,stats,section,image;
    id<MTLTexture> tex;
    Minute(fs::path dir):Engine(Physics(384,4,4)){
        const bool sparse=false; // The preview reads a plain texture.
        [constants setConstantValue:&sparse type:MTLDataTypeBool atIndex:0];
        a=buf(2*V);
        m1=buf(4*V);
        a1=buf(2*V);
        b=buf(2*V);
        rz=buf();
        params=buf(4);
        stats=buf(4*H);
        section=buf(4*N*Z);
        image=buf(4*W*D);
        readBuffer(dir/"levels.f32",levels);
        auto desc=[MTLTextureDescriptor new];
        desc.textureType=MTLTextureType3D;
        desc.width=352;desc.height=240;desc.depth=224;
        desc.pixelFormat=MTLPixelFormatR32Float;
        desc.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite;
        desc.storageMode=MTLStorageModePrivate;
        tex=[gpu.device newTextureWithDescriptor:desc];
        if(!tex) throw runtime_error("Metal allocation");
    }
    void step(float dt,bool enhanced) {
        struct Params {float dt,alpha; int row,mode;};
        for(float alpha:{0.f,.75f,1.f/3}) {
            auto u=alpha?m1:m;
            auto q=alpha?a1:a;
            *(Params*)params.contents={dt,alpha,173,0};
            begin();
            // Frame diagnostics already computed b for the first stage.
            if(alpha) run(@"thermo",128*Z,{q,levels,b});
            run(@"tendency",V,{u,q,levels,b,p,c,rz,spec},enhanced);
            run(@"evolve",V,{m,a,m1,a1,p,c,rz,spec,params});
            project(m1);
            finish();
        }
        swap(m,m1);swap(a,a1);
    }
    void preview(){
        [enc setTexture:tex atIndex:0];
        run(@"fogTexture",352*240*224,{b,levels});
        if(!states[@"render"]) states[@"render"]=gpu.pipeline(@"render",constants);
        [enc setComputePipelineState:states[@"render"]];
        constexpr float h=.416666667*(1225./736.)*4/1.62*800/288;
        Settings s={};
        s.corner.w=4;
        s.span={352*h,240*h,224*h,0};
        s.steps={h/6,h/3,0,0};
        s.sunDirection={-.2717f,.7660f,.5826f,0};
        s.sunColor={1,1,1,0};
        unsigned size[]={W,D},origin[]={0,0};
        [enc setBuffer:image offset:0 atIndex:0];
        [enc setBytes:&s length:sizeof s atIndex:1];
        [enc setBytes:size length:sizeof size atIndex:2];
        [enc setBytes:origin length:sizeof origin atIndex:3];
        [enc dispatchThreads:MTLSizeMake(W,D,1) threadsPerThreadgroup:MTLSizeMake(8,8,1)];
    }
    void simulate(fs::path dir,string key,bool enhanced,int duration){
        readBuffer(dir/("state-"+key+".f32"),a);
        memset(m.contents,0,m.length);
        string name=key+(enhanced?"-enhanced":"-natural");
        auto path=dir/name;
        fs::create_directories(path);
        ofstream log(path/"stats.csv"),frames(path/"linear.f32",ios::binary),cuts(path/"slice.f32",ios::binary);
        log<<"seconds,liquid_kg,rate,div,max_w,steps"<<endl;
        float t=0,rate=0;
        int steps=0;
        for(int target=0;target<=duration;target+=3) {
            do { @autoreleasepool {
                if(t<target){
                    float dt=min(target-t,.50f/max(.01f,rate));
                    step(dt,enhanced);
                    t+=dt;steps++;
                }
                begin();
                run(@"thermo",128*Z,{a,levels,b});
                run(@"columns",H,{m,b,levels,stats,section});
                if(t==target) preview();
                finish();
                double liquid=0;
                float div=0,w=0;
                rate=0;
                for(int j=0;j<H;j++) {
                    auto v=((simd_float4*)stats.contents)[j];
                    if(!isfinite(v.x+v.y+v.z+v.w)) throw runtime_error("nonfinite state");
                    liquid+=v.x*.016;
                    rate=max(rate,v.y);div=max(div,v.z);w=max(w,v.w);
                }
                if(div>1.e-4 || rate>10 || liquid<=0) throw runtime_error("unstable state");
                log<<t<<","<<liquid<<","<<rate<<","<<div<<","<<w<<","<<steps<<endl;
                if(t==target){
                    frames.write((char*)image.contents,image.length).flush();
                    cuts.write((char*)section.contents,section.length).flush();
                    if(!frames||!cuts||!log) throw runtime_error("output failed");
                    cout<<name<<" "<<t<<"s "<<liquid<<" kg w "<<w<<" div "<<div<<endl;
                }
            }}while(t<target);
        }
    }
};
int commandHeroMinute(int argc,char**argv) {
    @autoreleasepool {
        try {
            if(argc<2) return 2;
            fs::path dir(argv[1]);
            Minute e(dir);
            e.test();
            if(argc==3 && string(argv[2])=="test")return 0;
            for(string key:{"20-40","68-40","20-20","68-20","20-10","68-10"})
                for(bool mix:{true,false})
                    if(argc==2 || key==argv[2]) e.simulate(dir,key,mix,60);
        } catch(const exception& ex){ cerr<<ex.what()<<endl;return 1; }
    }
    return 0;
}
