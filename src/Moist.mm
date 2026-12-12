#include "Projection.hpp"
#include "Volume.hpp"
#include <filesystem>
#include <fstream>
#include <cmath>
#include <cstdio>
#include <algorithm>
namespace fs=std::filesystem;
constexpr unsigned N=64;
constexpr float dx=2000.f/N,dz=2400.f/N;
using Buffer=id<MTLBuffer>;
using Faces=std::array<Buffer,3>;
static float bubble(float x,float y,float z,float radius) {
    float r=std::sqrt(x*x+y*y+z*z)/radius;
    return r<1 ? std::pow(std::cos(.5f*M_PI*r),2) : 0;
}
#include "Terrain.hpp"
static void run(const fs::path &dir,bool reconstruct,bool surface,bool wide,bool crown,bool pulsed) {
    fs::create_directories(dir);
    Compute gpu(@PRESSURE_SHADER);
    GridLevel grid={{N,N,N,0},{1/dx,1/dx,1/dz,1},0};
    grid.size.w=surface?2:reconstruct; // select scalar reconstruction; xyz are the field extents
    auto allocate=[&](size_t count) {
        auto b=[gpu.device newBufferWithLength:count*4 options:MTLResourceStorageModeShared];
        if(!b) throw std::runtime_error("allocation failed");
        memset(b.contents,0,b.length);return b;
    };
    Faces vel,next;
    for(int a=0;a<3;++a){ vel[a]=allocate(N*N*(N+1));next[a]=allocate(N*N*(N+1)); }
    const size_t count=N*N*N;
    auto qt=allocate(count),theta=allocate(count),newQt=allocate(count),newTheta=allocate(count);
    auto buoyancy=allocate(count),liquid=allocate(count);
    double initialWater=0,exchange=0;
    struct Feed { size_t cell; unsigned source; float weight; };
    std::vector<Feed> feeds;
    Faces tags{},nextTags{};
    if(crown) for(unsigned a=0;a<3;++a){tags[a]=allocate(count);nextTags[a]=allocate(count);}
    std::vector<float> groundT(N*N),groundQ(N*N);
    if(surface) for(unsigned j=0;j<N;++j) for(unsigned i=0;i<N;++i) {
        float x=(i+.5f)/N,y=(j+.5f)/N;
        float T=2.2f*(1+1.5f*(2*terrain(x,y,42)-1));
        groundT[i+j*N]=T;
        groundQ[i+j*N]=.54f*.016f*std::exp(.06f*T)*(1+.14f*(2*terrain(x,y,73)-1));
    }
    for(unsigned k=0;k<N;++k) for(unsigned j=0;j<N;++j) for(unsigned i=0;i<N;++i) {
        float x=(i+.5f)*dx-1000,y=(j+.5f)*dx-1000,z=(k+.5f)*dz;
        float f=bubble(x+100,y,z-430,370)+.8f*bubble(x-175,y+70,z-330,270)
            +.7f*bubble(x+10,y-190,z-280,250);
        size_t idx=i+N*(j+N*k);
        if(surface) f=0;
        if(crown) {
            f=bubble(x,y,z-490,370);
            for(unsigned a=0;a<3;++a) {
                double angle=a*2*M_PI/3;
                float shape=bubble(x-175*std::cos(angle),y-175*std::sin(angle),z-300,200);
                if(shape>0) feeds.push_back({idx,a,shape});
            }
        }
        float water=(surface?.54f:.83f)*.016f*std::exp(-z/1500.f)+.0054f*f;
        ((float*)qt.contents)[idx]=water;((float*)theta.contents)[idx]=2.1f*f;
        initialWater+=water;
    }
    auto adjust=gpu.pipeline(@"adjustMoist"),momentum=gpu.pipeline(@"thermalMomentum"),scalar=gpu.pipeline(@"thermalScalar");
    auto pass=[&](id<MTLCommandBuffer> cmd,id<MTLComputePipelineState> pipe,std::initializer_list<Buffer> fields,int axis=-1) {
        auto e=[cmd computeCommandEncoder]; [e setComputePipelineState:pipe]; [e setBytes:&grid length:sizeof(grid) atIndex:0];
        unsigned slot=1;for(auto field:fields) [e setBuffer:field offset:0 atIndex:slot++];
        auto n=grid.size;
        if(axis>=0){ [e setBytes:&axis length:4 atIndex:slot];++n[axis]; }
        [e dispatchThreads:MTLSizeMake(n.x,n.y,n.z) threadsPerThreadgroup:MTLSizeMake(4,4,4)]; [e endEncoding];
    };
    auto cmd=[gpu.queue commandBuffer];pass(cmd,adjust,{theta,qt,buoyancy,liquid});Compute::finish(cmd);
    std::ofstream log(dir/"diagnostics.csv"); log<<"seconds,liquid_kg,centroid_m,peak_w_m_s,total_water_relative_drift,base_m,top_m,cloud_mean_w_m_s\n";
    std::ofstream crownLog;
    if(crown) {
        crownLog.open(dir/"crown.csv");
        crownLog<<"seconds,top_m,tracking_height_m,upper_diameter_rms_m,tag0_in_cap,tag1_in_cap,tag2_in_cap\n";
    }
    double time=0;
    for(unsigned frame=0;frame<=(crown?45:surface?30:16);++frame) {
        double target=frame*(crown?5:surface?20:10);
        while(time+1e-5<target) { @autoreleasepool {
            double rate=0;
            for(unsigned a=0;a<3;++a) {
                auto v=(float*)vel[a].contents;float peak=0;
                for(size_t i=0;i<vel[a].length/4;++i) peak=std::max(peak,std::abs(v[i]));
                rate+=peak*grid.inv[a];
            }
            double dt=std::min({target-time,1.5,.6/(rate+.01)});
            grid.inv.w=1/dt;
            if(surface) {
                float mix=-std::expm1(-dt/8.);
                for(unsigned i=0;i<N*N;++i) {
                    auto &q=((float*)qt.contents)[i],&t=((float*)theta.contents)[i];
                    float old=q;q+=mix*(groundQ[i]-q);t+=mix*(groundT[i]-t);
                    exchange+=double(q)-old;
                }
            }
            if(crown) {
                // Integrate the sinusoidal modulation exactly across this timestep.
                const double omega=2*M_PI/75;
                double duration[3];
                for(unsigned a=0;a<3;++a) {
                    double phase=a*2*M_PI/3;
                    duration[a]=dt+(pulsed?.95*(std::sin(omega*(time+dt)+phase)-std::sin(omega*time+phase))/omega:0);
                }
                for(auto feed:feeds) {
                    float dose=feed.weight*duration[feed.source];
                    float &q=((float*)qt.contents)[feed.cell],old=q;
                    q+=dose*.00010f;
                    ((float*)theta.contents)[feed.cell]+=dose*.055f;
                    ((float*)tags[feed.source].contents)[feed.cell]+=dose;
                    exchange+=double(q)-old;
                }
            }
            auto c=[gpu.queue commandBuffer];
            if(surface || crown) pass(c,adjust,{theta,qt,buoyancy,liquid});
            for(int a=0;a<3;++a) pass(c,momentum,{vel[0],vel[1],vel[2],buoyancy,next[a]},a);
            Compute::finish(c);project(gpu,grid,next);std::swap(vel,next);
            c=[gpu.queue commandBuffer];
            pass(c,scalar,{vel[0],vel[1],vel[2],qt,newQt});
            pass(c,scalar,{vel[0],vel[1],vel[2],theta,newTheta});
            if(crown) for(unsigned a=0;a<3;++a) {
                pass(c,scalar,{vel[0],vel[1],vel[2],tags[a],nextTags[a]});
                std::swap(tags[a],nextTags[a]);
            }
            std::swap(qt,newQt);std::swap(theta,newTheta);
            pass(c,adjust,{theta,qt,buoyancy,liquid});Compute::finish(c);time+=dt;
        } }
        Volume volume{}; volume.density.resize(count);
        for(int a=0;a<3;++a){volume.n[a]=N;volume.spacing[a]=a==2?dz:dx;}
        double water=0,mass=0,height=0; float peakW=0; double base=INFINITY,top=0,cloudW=0,cloudWeight=0;
        auto w=(float*)vel[2].contents;
        for(size_t i=0;i<count;++i) {
            float l=((float*)liquid.contents)[i],q=((float*)qt.contents)[i],t=((float*)theta.contents)[i];
            double z=(i/(N*N)+.5)*dz;
            double expected=std::max(0.,q-.016*std::exp(.06*(t+2490*l)-z/1500));
            if(!(l>=0 && q>=l && std::abs(l-expected)<2e-7)) throw std::runtime_error("saturation closure failed");
            if(l>1e-5) {
                base=std::min(base,z);top=std::max(top,z);
                cloudW+=l*.5*(w[i]+w[i+N*N]);cloudWeight+=l;
            }
            water+=q;mass+=l;height+=l*z;
            volume.density[i]=l*37.5f; // renderer scale 4 gives 150 m^-1 per liquid mass fraction
        }
        for(size_t i=0;i<vel[2].length/4;++i) peakW=std::max(peakW,((float*)vel[2].contents)[i]);
        double drift=(water-initialWater-exchange)/initialWater;
        if(!(std::abs(drift)<2e-5 && (surface || mass>0))) throw std::runtime_error("invalid water budget");
        log<<target<<','<<mass*dx*dx*dz<<','<<(mass?height/mass:0)<<','<<peakW<<','<<drift<<','<<(cloudWeight?base:0)<<','<<top<<','<<(cloudWeight?cloudW/cloudWeight:0)<<'\n';
        // Vertical transect through the strongest updraft in each snapshot.
        const size_t peakFace=std::max_element(w,w+vel[2].length/4)-w;
        unsigned row=(peakFace/N)%N;
        std::ofstream slice(dir/("slice-"+std::to_string(frame)+".csv"));
        slice<<"x_m,y_m,z_m,liquid_kg_kg,w_m_s\n";
        for(unsigned k=0;k<N;++k) for(unsigned i=0;i<N;++i) {
            size_t cell=i+N*(row+N*k);
            slice<<(i+.5)*dx<<','<<(row+.5)*dx<<','<<(k+.5)*dz<<','
                 <<((float*)liquid.contents)[cell]<<','<<.5*(w[cell]+w[cell+N*N])<<'\n';
        }
        float trackingHeight=0;
        if(crown) {
            double capMass=0,sumZ=0,sumR2=0,sumX=0,sumY=0,tagSum[3]={};
            for(size_t i=0;i<count;++i) {
                double z=(i/(N*N)+.5)*dz, l=((float*)liquid.contents)[i];
                if(z<top-225 || l<=1e-5) continue;
                double x=(i%N+.5)*dx-1000,y=((i/N)%N+.5)*dx-1000;
                capMass+=l; sumZ+=l*z; sumX+=l*x; sumY+=l*y; sumR2+=l*(x*x+y*y);
                for(unsigned a=0;a<3;++a) tagSum[a]+=l*((float*)tags[a].contents)[i];
            }
            if(!(capMass>0)) throw std::runtime_error("empty crown");
            trackingHeight=sumZ/capMass;
            double variance=sumR2/capMass-(sumX*sumX+sumY*sumY)/(capMass*capMass);
            crownLog<<target<<','<<top<<','<<trackingHeight<<','<<2*std::sqrt(std::max(0.,variance));
            for(double s:tagSum) crownLog<<','<<s/capMass;
            crownLog<<'\n';
        }
        for(int view=1;view<=2;++view) {
            auto path=dir/("view"+std::to_string(view)+"-"+std::to_string(frame)+".pfm");
            render(volume,path.c_str(),view+(crown?4:wide?2:0),trackingHeight);
        }
    }
}
int main(int argc,char**argv){ @autoreleasepool {try {
    std::string scene=argc>=3?argv[2]:"";
    bool crown=scene=="--crown-steady" || scene=="--crown-pulsed";
    if(argc<2 || argc>4 || (argc==4 && (std::string(argv[3])!="--wide" || crown))
        || (!scene.empty() && !crown && scene!="--linear-scalars" && scene!="--stormscapes"))
        throw std::runtime_error("usage: moist_thermal output-directory [--linear-scalars|--stormscapes|--crown-steady|--crown-pulsed] [--wide]");
    run(argv[1],argc>=3,scene=="--stormscapes",argc==4,crown,scene=="--crown-pulsed");return 0;
} catch(const std::exception &e){fprintf(stderr,"%s\n",e.what());return 1;} } }
