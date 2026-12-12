#include "../src/Projection.hpp"
#include <cmath>
#include <cstdio>
#include <algorithm>

static size_t idx(simd_uint4 n,unsigned i,unsigned j,unsigned k) {
    return i+size_t(n.x)*(j+size_t(n.y)*k);
}
static void trial(Compute &gpu,unsigned resolution,bool uniform,float inverseH=0) {
    GridLevel grid={{resolution,resolution,resolution,0},{resolution/20.f,resolution/25.f,resolution/30.f,4}};
    grid.inverseScaleHeight=inverseH;
    auto n=grid.size;
    auto pressure=[&](int i,int j,int k) {
        return std::cos(2*M_PI*(i+.5)/n.x)*std::sin(2*M_PI*(j+.5)/n.y)*std::cos(M_PI*(k+.5)/n.z);
    };
    std::array<id<MTLBuffer>,3> faces;
    simd_float4 drift={.25f,-.125f,0,0};
    for(unsigned a=0;a<3;++a) {
        auto shape=n; ++shape[a];
        faces[a]=[gpu.device newBufferWithLength:4ul*shape.x*shape.y*shape.z options:MTLResourceStorageModeShared];
        auto values=(float*)faces[a].contents;
        for(int k=0;k<int(shape.z);++k) for(int j=0;j<int(shape.y);++j) for(int i=0;i<int(shape.x);++i) {
            double diff=pressure(i,j,k)-pressure(i-(a==0),j-(a==1),k-(a==2));
            values[idx(shape,i,j,k)]=uniform?drift[a]:drift[a]+diff*grid.inv[a]/grid.inv.w;
        }
    }
    auto stats=project(gpu,grid,faces);
    double peak=0,error=0;
    for(unsigned k=0;k<n.z;++k) for(unsigned j=0;j<n.y;++j) for(unsigned i=0;i<n.x;++i) {
        double divergence=0;
        for(unsigned a=0;a<3;++a) {
            auto shape=n; ++shape[a]; auto values=(float*)faces[a].contents;
            float lo=values[idx(shape,i,j,k)],hi=values[idx(shape,i+(a==0),j+(a==1),k+(a==2))];
            double lowDensity=std::exp(-(k+(a==2?0:.5))*inverseH/grid.inv.z);
            double highDensity=std::exp(-(k+(a==2?1:.5))*inverseH/grid.inv.z);
            divergence+=(highDensity*hi-lowDensity*lo)*grid.inv[a];
            error=std::max({error,std::abs(double(lo)-drift[a]),std::abs(double(hi)-drift[a])});
            if(a==2 && ((k==0 && lo!=0)||(k+1==n.z && hi!=0))) throw std::runtime_error("wall leak");
        }
        peak=std::max(peak,std::abs(divergence));
    }
    printf("%u^3 cycles=%u relative residual=%.3g measured max div=%.3g max face error=%.3g\n",
           resolution,stats.cycles,stats.relativeResidual,peak,error);
    if(!(peak<1e-5 && error<1e-5)) throw std::runtime_error("manufactured projection failed");
}
int main() { @autoreleasepool { try {
    Compute gpu(@PRESSURE_SHADER);
    trial(gpu,8,true);
    for(unsigned n:{8,16,32}) trial(gpu,n,false);
    trial(gpu,16,false,1.f/40);
    return 0;
} catch(const std::exception &e) {fprintf(stderr,"%s\n",e.what()); return 1;} } }
