#include "Projection.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <random>

using Buffer=id<MTLBuffer>;
namespace fs=std::filesystem;
struct Level { double z,theta,q,u,v; };

static std::vector<simd_float4> profiles(const char *path,unsigned nz,double dz) {
    std::ifstream in(path);
    double p0,theta0,q0;
    if(!(in>>p0>>theta0>>q0)) throw std::runtime_error("unreadable SCMS sounding");
    std::vector<Level> levels;
    for(Level l;in>>l.z>>l.theta>>l.q>>l.u>>l.v;) {
        if(l.u!=0 || l.v!=0) throw std::runtime_error("expected zero-wind SCMS profile");
        l.q*=.001; levels.push_back(l);
    }
    std::sort(levels.begin(),levels.end(),[](auto a,auto b){return a.z<b.z;});
    if(levels.empty() || levels.front().z!=0 || levels.back().z<nz*dz)
        throw std::runtime_error("incomplete sounding");
    auto sample=[&](double z) {
        auto b=std::upper_bound(levels.begin(),levels.end(),z,[](double z,auto l){return z<l.z;});
        auto a=b-1; double f=(z-a->z)/(b->z-a->z);
        return Level{z,a->theta+f*(b->theta-a->theta),a->q+f*(b->q-a->q),0,0};
    };
    double exner=std::pow(p0/1000,287./1004),z=0;
    std::vector<simd_float4> result;
    for(unsigned k=0;k<nz;++k) {
        double target=(k+.5)*dz;
        while(z<target) {
            double step=std::min(5.,target-z);auto l=sample(z+.5*step);
            exner-=9.81*step/(1004*l.theta*(1+.608*l.q));z+=step;
        }
        auto l=sample(z);
        result.push_back(simd_float4{float(l.theta),float(l.q),float(exner),float(1e5*std::pow(exner,1004./287))});
    }
    return result;
}
static void run(const char *sonde,const fs::path &dir,unsigned n) {
    if(n!=40 && n!=80 && n!=200) throw std::runtime_error("use 40, 80 or 200 horizontal cells");
    const unsigned nz=4*n/5;
    const float dx=10000.f/n;
    const size_t count=size_t(n)*n*nz;
    fs::create_directories(dir);
    std::ofstream log(dir/"series.csv");
    log<<"seconds,base_m,top_m,peak_w_m_s,max_liquid_kg_kg,water_budget_relative\n";
    Compute gpu(@PRESSURE_SHADER);
    GridLevel grid={{n,n,nz,1},{1/dx,1/dx,1/dx,1},0};
    auto allocate=[&](size_t bytes) {
        auto b=[gpu.device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        if(!b) throw std::runtime_error("allocation failed");
        memset(b.contents,0,bytes);return b;
    };
    std::array<Buffer,3> vel,next;
    for(int a=0;a<3;++a) {
        size_t size=4ul*(n+(a==0))*(n+(a==1))*(nz+(a==2));
        vel[a]=allocate(size);next[a]=allocate(size);
    }
    auto env=profiles(sonde,nz,dx);
    auto profile=allocate(env.size()*sizeof(env[0]));memcpy(profile.contents,env.data(),profile.length);
    auto theta=allocate(count*4),q=allocate(count*4),nextTheta=allocate(count*4),nextQ=allocate(count*4);
    auto b=allocate(count*4),l=allocate(count*4);
    std::mt19937 rng(19950722);
    std::uniform_real_distribution<float> noise(-1,1);
    double initial=0,injected=0;
    std::vector<double> forcing(n*n);
    for(size_t i=0;i<count;++i) {
        unsigned k=i/(n*n);bool perturb=(k+.5)*dx<1000;
        ((float*)theta.contents)[i]=env[k].x-300+(perturb?.01f*noise(rng):0);
        float qt=env[k].y+(perturb?.000025f*noise(rng):0);
        ((float*)q.contents)[i]=qt;initial+=qt;
        if(k==0) {
            double x=(i%n+.5)*dx-5000,y=(i/n+.5)*dx-5000;
            forcing[i]=3*std::exp(-(x*x+y*y)/(1700.*1700));
        }
    }
    auto mom=gpu.pipeline(@"thermalMomentum"),adv=gpu.pipeline(@"thermalScalar"),adjust=gpu.pipeline(@"scmsAdjust");
    auto pass=[&](id<MTLCommandBuffer> cmd,id<MTLComputePipelineState> pipe,std::initializer_list<Buffer> buffers,int axis=-1) {
        auto enc=[cmd computeCommandEncoder];[enc setComputePipelineState:pipe];
        [enc setBytes:&grid length:sizeof(grid) atIndex:0];unsigned slot=1;
        for(auto field:buffers) [enc setBuffer:field offset:0 atIndex:slot++];
        auto size=grid.size;
        if(axis>=0){[enc setBytes:&axis length:4 atIndex:slot];++size[axis];}
        [enc dispatchThreads:MTLSizeMake(size.x,size.y,size.z) threadsPerThreadgroup:MTLSizeMake(4,4,4)];
        [enc endEncoding];
    };
    double time=0;
    for(int target=0;target<=10800;target+=120) {
        while(time<target-1e-7) { @autoreleasepool {
            double rate=0;
            for(auto f:vel) {
                auto v=(float*)f.contents;double peak=0;
                for(size_t i=0;i<f.length/4;++i) peak=std::max(peak,std::abs(double(v[i])));
                rate+=peak/dx;
            }
            double dt=std::min({12.,.45/(rate+.005),target-time});
            grid.inv.w=1/dt;
            for(size_t i=0;i<n*n;++i) {
                double duration=dt/dx*(time<3600?1:forcing[i]);
                ((float*)theta.contents)[i]+=.1*duration;
                ((float*)q.contents)[i]+=.00004*duration;injected+=.00004*duration;
            }
            // Apply bottom stress from frozen cell-centered horizontal winds, interpolated
            // to adjacent faces. Periodic copies receive identical tendencies.
            std::vector<simd_float2> drag(n*n);
            auto u=(float*)vel[0].contents,v=(float*)vel[1].contents;
            for(unsigned j=0;j<n;++j) for(unsigned i=0;i<n;++i) {
                simd_float2 h={.5f*(u[i+(n+1)*j]+u[i+1+(n+1)*j]),.5f*(v[i+n*j]+v[i+n*(j+1)])};
                drag[i+n*j]=-h*float(std::min(1.,.28*.28*dt/(dx*std::max(.0001,double(simd_length(h))))));
            }
            for(unsigned j=0;j<n;++j) for(unsigned i=0;i<=n;++i)
                u[i+(n+1)*j]+=.5f*(drag[i%n+n*j].x+drag[(i+n-1)%n+n*j].x);
            for(unsigned j=0;j<=n;++j) for(unsigned i=0;i<n;++i)
                v[i+n*j]+=.5f*(drag[i+n*(j%n)].y+drag[i+n*((j+n-1)%n)].y);
            auto cmd=[gpu.queue commandBuffer];
            pass(cmd,adjust,{theta,q,profile,b,l});
            for(int a=0;a<3;++a) pass(cmd,mom,{vel[0],vel[1],vel[2],b,next[a]},a);
            Compute::finish(cmd);project(gpu,grid,next);std::swap(vel,next);
            cmd=[gpu.queue commandBuffer];
            pass(cmd,adv,{vel[0],vel[1],vel[2],theta,nextTheta});
            pass(cmd,adv,{vel[0],vel[1],vel[2],q,nextQ});
            Compute::finish(cmd);std::swap(q,nextQ);std::swap(theta,nextTheta);time+=dt;
        } }
        auto cmd=[gpu.queue commandBuffer];pass(cmd,adjust,{theta,q,profile,b,l});Compute::finish(cmd);
        double sum=0,base=8000,top=0,maxL=0,maxW=0;
        std::ofstream slice;
        if(target%600==0){slice.open(dir/("xz-"+std::to_string(target)+".csv"));slice<<"x_m,z_m,liquid_g_kg,w_m_s\n";}
        for(size_t i=0;i<count;++i) {
            double water=((float*)q.contents)[i],liq=((float*)l.contents)[i],z=(i/(n*n)+.5)*dx;
            if(!(water>=0 && liq>=0 && liq<=water)) throw std::runtime_error("invalid moisture");
            sum+=water;maxL=std::max(maxL,liq);
            if(liq>1e-5){base=std::min(base,z);top=std::max(top,z);}
            auto w=(float*)vel[2].contents;
            double wc=.5*(w[i]+w[i+n*n]);maxW=std::max(maxW,wc);
            // Average adjacent center rows to sample the workshop plane at y=5 km.
            if(slice.is_open() && i/n%n==n/2) {
                double wl=.5*(w[i-n]+w[i-n+n*n]);
                slice<<(i%n+.5)*dx<<','<<z<<','<<500*(liq+((float*)l.contents)[i-n])<<','<<.5*(wc+wl)<<'\n';
            }
        }
        double drift=(sum-initial-injected)/initial;
        if(!std::isfinite(drift)||std::abs(drift)>1e-4) throw std::runtime_error("water budget failed");
        log<<target<<','<<(top?base:0)<<','<<top<<','<<maxW<<','<<maxL<<','<<drift<<std::endl;
    }
}
int main(int argc,char** argv){ @autoreleasepool {try{
    if(argc!=4) throw std::runtime_error("usage: scms_case sounding.txt output-directory horizontal-cells");
    run(argv[1],argv[2],std::stoul(argv[3]));return 0;
}catch(const std::exception &e){std::cerr<<e.what()<<'\n';return 1;}}}
