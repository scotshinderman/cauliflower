#include "Projection.hpp"
#include "Volume.hpp"
#include <filesystem>
#include <fstream>
#include <iostream>
#include <cmath>
#include <algorithm>

namespace fs=std::filesystem;
using Buffer=id<MTLBuffer>;
static void run(const fs::path &root,bool wide) {
    unsigned n,nz;float dz,H;
    if(!(std::ifstream(root/"mesh.txt")>>n>>nz>>dz>>H) || n!=128 || nz!=192 || dz<=0 || H<=0)
        throw std::runtime_error("invalid LMU mesh");
    Compute gpu(@PRESSURE_SHADER);
    GridLevel g={{n,n,nz,1},{.02f,.02f,1/dz,1},1/H};
    size_t count=size_t(n)*n*nz;
    auto allocate=[&](size_t bytes) {
        auto b=[gpu.device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        if(!b) throw std::runtime_error("allocation failed");return b;
    };
    auto load=[&](std::string name,size_t bytes) {
        auto b=allocate(bytes);auto path=root/(name+".f32");
        if(fs::file_size(path)!=bytes || !std::ifstream(path,std::ios::binary).read((char*)b.contents,bytes))
            throw std::runtime_error("invalid "+path.string());
        return b;
    };
    std::array<Buffer,3> vel,next;
    for(unsigned a=0;a<3;++a) {
        size_t bytes=4ul*(n+(a==0))*(n+(a==1))*(nz+(a==2));
        vel[a]=load(std::string(1,"uvw"[a]),bytes); next[a]=allocate(bytes);
    }
    auto q=load("q",4*count),theta=load("theta",4*count),profile=load("profile",16*nz);
    auto qNext=allocate(4*count),tNext=allocate(4*count),b=allocate(4*count),l=allocate(4*count);
    auto density=load("rho",4*nz);
    auto momentum=gpu.pipeline(@"thermalMomentum"),scalar=gpu.pipeline(@"thermalScalar"),adjust=gpu.pipeline(@"scmsAdjust");
    auto pass=[&](id<MTLCommandBuffer> cmd,id<MTLComputePipelineState> pipe,std::initializer_list<Buffer> fields,int a=-1) {
        auto e=[cmd computeCommandEncoder]; [e setComputePipelineState:pipe]; [e setBytes:&g length:sizeof(g) atIndex:0];
        unsigned slot=1; for(auto f:fields) [e setBuffer:f offset:0 atIndex:slot++];
        auto size=g.size;
        if(a>=0){[e setBytes:&a length:4 atIndex:slot];++size[a];}
        [e dispatchThreads:MTLSizeMake(size.x,size.y,size.z) threadsPerThreadgroup:MTLSizeMake(4,4,4)];[e endEncoding];
    };
    int cx,cy;
    if(!(std::ifstream(root/"roi.txt")>>cx>>cy)) throw std::runtime_error("missing ROI");
    constexpr int side=40;
    auto frame=[&](Buffer liquid,std::string name) {
        Volume v{};v.n[0]=v.n[1]=side;v.n[2]=nz;v.spacing[0]=v.spacing[1]=50;v.spacing[2]=dz;
        auto data=(float*)liquid.contents,rho=(float*)density.contents;
        v.density.reserve(side*side*nz);
        for(unsigned k=0;k<nz;++k) for(int j=0;j<side;++j) for(int i=0;i<side;++i) {
            unsigned x=(cx+i-side/2+int(n))%n,y=(cy+j-side/2+int(n))%n;
            v.density.push_back(37.5f*rho[k]*data[x+n*(y+n*k)]);
        }
        // Store the same crop before optical scaling for direct liquid-field comparison.
        std::ofstream field(root/(name+"-crop.f32"),std::ios::binary);
        for(unsigned k=0;k<nz;++k) for(int j=0;j<side;++j) for(int i=0;i<side;++i) {
            unsigned x=(cx+i-side/2+int(n))%n,y=(cy+j-side/2+int(n))%n;
            field.write(reinterpret_cast<const char*>(data+x+n*(y+n*k)),sizeof(float));
        }
        if(!field) throw std::runtime_error("crop output failed");
        render(v,(root/(name+".pfm")).c_str(),5,1300);
    };
    auto ref0=load("ref0",4*count);
    auto initialVelocity=project(gpu,g,vel);
    std::cerr<<"initial projection residual "<<initialVelocity.relativeResidual<<" in "<<initialVelocity.cycles<<" cycles\n";
    std::ofstream metrics(root/"continuation.csv");
    metrics<<"seconds,liquid_mass_ratio,relative_L1,persistence_relative_L1,cloud_IoU,reference_peak_gkg\n";
    int time=0;
    for(int target=0;target<=(wide?120:60);target+=10) {
        if(!wide && target!=0 && target!=10 && target!=30 && target!=60)continue;
        while(time<target) { @autoreleasepool {
            g.inv.w=1; // 1 s; check the advective CFL before each update
            double cfl=0;
            for(unsigned a=0;a<3;++a) {
                auto data=(float*)vel[a].contents; float peak=0;
                for(size_t i=0;i<vel[a].length/4;++i) peak=std::max(peak,std::abs(data[i]));
                cfl+=peak*g.inv[a];
            }
            if(!(cfl<.85)) throw std::runtime_error("CFL exceeded");
            auto c=[gpu.queue commandBuffer];pass(c,adjust,{theta,q,profile,b,l});
            for(int a=0;a<3;++a) pass(c,momentum,{vel[0],vel[1],vel[2],b,next[a]},a);
            Compute::finish(c);project(gpu,g,next);std::swap(vel,next);
            c=[gpu.queue commandBuffer];pass(c,scalar,{vel[0],vel[1],vel[2],q,qNext});
            pass(c,scalar,{vel[0],vel[1],vel[2],theta,tNext});Compute::finish(c);
            std::swap(q,qNext);std::swap(theta,tNext);++time;
        } }
        auto c=[gpu.queue commandBuffer];pass(c,adjust,{theta,q,profile,b,l});Compute::finish(c);
        if(wide){
            std::ofstream out(root/("wide-"+std::to_string(target)+".f32"),std::ios::binary);
            auto liquid=(float*)l.contents,water=(float*)q.contents;
            for(size_t i=0;i<count;++i)liquid[i]/=1-water[i];
            out.write((char*)liquid,count*sizeof(float));
            if(!out)throw std::runtime_error("wide field write failed");
            continue;
        }
        auto reference=load("ref"+std::to_string(target),4*count);
        double truth=0,pred=0,error=0,persistence=0,peak=0;
        unsigned both=0,either=0;
        auto model=(float*)l.contents,qt=(float*)q.contents,ref=(float*)reference.contents,initial=(float*)ref0.contents;
        for(size_t i=0;i<count;++i) {
            model[i]/=(1-qt[i]); // convert diagnostic specific liquid to mixing ratio
            if(!(model[i]>=0 && qt[i]>0 && qt[i]<.03 && std::isfinite(model[i]))) throw std::runtime_error("invalid state");
            float rho=((float*)density.contents)[i/(n*n)];
            truth+=rho*ref[i];pred+=rho*model[i];error+=rho*std::abs(model[i]-ref[i]);
            persistence+=rho*std::abs(initial[i]-ref[i]);peak=std::max(peak,double(ref[i]));
            bool x=model[i]>1e-5,y=ref[i]>1e-5;both+=x&&y;either+=x||y;
        }
        metrics<<time<<','<<pred/truth<<','<<error/truth<<','<<persistence/truth<<','<<double(both)/either<<','<<1000*peak<<std::endl;
        frame(reference,"archive-"+std::to_string(time));frame(l,"metal-"+std::to_string(time));
    }
}
int main(int argc,char**argv){@autoreleasepool{try{
    if(argc!=2 && !(argc==3 && std::string(argv[2])=="wide")) throw std::runtime_error("usage: lmu_continue prepared-directory");
    run(argv[1],argc==3);return 0;
}catch(const std::exception &e){std::cerr<<e.what()<<'\n';return 1;}}}
