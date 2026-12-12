#include "Projection.hpp"
#include <cmath>
#include <cstdio>
#include <algorithm>

// Compare a dry, isolated thermal at a common buoyancy centroid height.
namespace {
constexpr unsigned N=32;
constexpr float dx=62.5f,dz=93.75f,dt=2;
using Faces=std::array<id<MTLBuffer>,3>;
struct Measures { double z=0,radius=0,speed=0,curl=0,mass=0; };
size_t cell(unsigned i,unsigned j,unsigned k) { return i+N*(j+N*k); }
Measures measure(id<MTLBuffer> b,const Faces &vel,float inverseH) {
    Measures m;
    auto scalar=(float*)b.contents;
    auto face=[&](unsigned a,unsigned i,unsigned j,unsigned k) {
        return ((float*)vel[a].contents)[i+(N+(a==0))*(j+(N+(a==1))*k)];
    };
    auto centered=[&](unsigned a,unsigned i,unsigned j,unsigned k) {
        return .5*(face(a,i,j,k)+face(a,i+(a==0),j+(a==1),k+(a==2)));
    };
    double total=0;
    for(unsigned k=0;k<N;++k) for(unsigned j=0;j<N;++j) for(unsigned i=0;i<N;++i) {
        double q=scalar[cell(i,j,k)],z=(k+.5)*dz;
        if(!std::isfinite(q) || q< -1e-7) throw std::runtime_error("invalid buoyancy");
        total+=q; m.mass+=q*std::exp(-z*inverseH); m.z+=q*z;
        double x=(i+.5-N*.5)*dx,y=(j+.5-N*.5)*dx;
        m.radius+=q*(x*x+y*y); m.speed+=q*centered(2,i,j,k);
        // Horizontal vorticity includes the azimuthal circulation of the thermal.
        double wy=(centered(0,i,j,std::min(k+1,N-1))-centered(0,i,j,k?k-1:0))/(2*dz)
                 -(centered(2,(i+1)%N,j,k)-centered(2,(i+N-1)%N,j,k))/(2*dx);
        double wx=(centered(2,i,(j+1)%N,k)-centered(2,i,(j+N-1)%N,k))/(2*dx)
                 -(centered(1,i,j,std::min(k+1,N-1))-centered(1,i,j,k?k-1:0))/(2*dz);
        m.curl+=q*(wx*wx+wy*wy);
    }
    m.z/=total;m.radius=std::sqrt(m.radius/total);m.speed/=total;m.curl=std::sqrt(m.curl/total);
    return m;
}
void run(Compute &gpu,float inverseH) {
    GridLevel grid={{N,N,N,0},{1/dx,1/dx,1/dz,1/dt},inverseH};
    auto allocate=[&](size_t count) {
        auto buf=[gpu.device newBufferWithLength:count*sizeof(float) options:MTLResourceStorageModeShared];
        if(!buf) throw std::runtime_error("thermal allocation failed");
        memset(buf.contents,0,buf.length);
        return buf;
    };
    Faces vel,next;
    for(int a=0;a<3;++a) {vel[a]=allocate(N*N*(N+1));next[a]=allocate(N*N*(N+1));}
    auto b=allocate(N*N*N),nextB=allocate(N*N*N);
    for(unsigned k=0;k<N;++k) for(unsigned j=0;j<N;++j) for(unsigned i=0;i<N;++i) {
        double x=(i+.5-N*.5)*dx,y=(j+.5-N*.5)*dx,z=(k+.5)*dz-550;
        double r=std::sqrt(x*x+y*y+z*z)/300;
        if(r<1) ((float*)b.contents)[cell(i,j,k)]=.16*std::pow(std::cos(.5*M_PI*r),2);
    }
    auto momentum=gpu.pipeline(@"thermalMomentum"),scalar=gpu.pipeline(@"thermalScalar");
    auto previous=measure(b,vel,inverseH);
    double initialMass=previous.mass;
    for(unsigned step=1;step<=200;++step) { @autoreleasepool {
        auto advance=[&](bool transport) {
            auto cmd=[gpu.queue commandBuffer];
            for(unsigned a=0;a<(transport?1u:3u);++a) {
                auto enc=[cmd computeCommandEncoder];
                [enc setComputePipelineState:transport?scalar:momentum];
                [enc setBytes:&grid length:sizeof(grid) atIndex:0];
                for(unsigned v=0;v<3;++v) [enc setBuffer:vel[v] offset:0 atIndex:v+1];
                [enc setBuffer:b offset:0 atIndex:4]; [enc setBuffer:transport?nextB:next[a] offset:0 atIndex:5];
                auto n=grid.size;
                if(!transport) { [enc setBytes:&a length:sizeof(a) atIndex:6]; n[a]++; }
                [enc dispatchThreads:MTLSizeMake(n.x,n.y,n.z) threadsPerThreadgroup:MTLSizeMake(4,4,4)];
                [enc endEncoding];
            }
            Compute::finish(cmd);
        };
        advance(false); project(gpu,grid,next); std::swap(vel,next);
        double cfl=0;
        for(unsigned a=0;a<3;++a) {
            auto f=(float*)vel[a].contents; double peak=0;
            for(unsigned i=0;i<N*N*(N+1);++i) peak=std::max(peak,std::abs(double(f[i])));
            cfl+=dt*grid.inv[a]*peak;
        }
        if(!(cfl<1)) throw std::runtime_error("thermal CFL exceeded");
        advance(true);std::swap(b,nextB);
        auto m=measure(b,vel,inverseH);
        if(std::abs(m.mass/initialMass-1)>2e-5) throw std::runtime_error("scalar budget drift");
        constexpr double target=650;
        if(m.z>=target) {
            double f=(target-previous.z)/(m.z-previous.z);
            auto interp=[&](double x,double y){return x+f*(y-x);};
            printf("%s z=650m time=%.3fs rms_radius=%.3fm mean_w=%.5fm/s rms_horizontal_curl=%.7f/s scalar_budget_drift=%.3g\n",
                   inverseH?"anelastic":"Boussinesq",(step-1+f)*dt,interp(previous.radius,m.radius),
                   interp(previous.speed,m.speed),interp(previous.curl,m.curl),m.mass/initialMass-1);
            return;
        }
        previous=m;
    } }
    throw std::runtime_error("thermal failed to reach comparison height");
}
}
int main() { @autoreleasepool { try {
    Compute gpu(@PRESSURE_SHADER);run(gpu,0);run(gpu,1.f/8000);return 0;
} catch(const std::exception &e) {fprintf(stderr,"%s\n",e.what());return 1;} } }
