#include "Projection.hpp"
#include "Terrain.hpp"
#include "Volume.hpp"
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iomanip>
namespace fs=std::filesystem;
using Buffer=id<MTLBuffer>;

static double saturation(double T,double p){
    double c=T-273.15;return 380.16/p*std::exp(17.67*c/(c+243.5));
}
struct Scene {
    const unsigned N,K;
    const float dx,dz;
    const size_t cells;
    const bool freeCase;
    Buffer viscosity;
    id<MTLComputePipelineState> mixing;
    Compute gpu{@PRESSURE_SHADER};
    GridLevel g={{N,N,K,1},{1/dx,1/dx,1/dz,1},0};
    std::array<Buffer,3> vel,next;
    Buffer q,theta,newQ,newTheta,b,l,profile,curl,loadingFlag;
    id<MTLComputePipelineState> state,mom,adv,vort,conf;
    double time=0,exchange=0,initial=0;
    int cx=0,cy=0;
    std::vector<float> heat=std::vector<float>(N*N),vapor=heat;
    Buffer alloc(size_t bytes){
        auto f=[gpu.device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        if(!f)throw std::runtime_error("allocation failed");
        memset(f.contents,0,bytes);return f;
    }
    explicit Scene(bool stableLayer=false,bool liquidLoading=false,unsigned freeN=0):
        N(freeN?freeN:64),K(freeN?freeN:96),dx(freeN?2560.f/N:75),dz(freeN?dx:100),
        cells(size_t(N)*N*K),freeCase(freeN!=0){
        auto loading=alloc(sizeof(unsigned));
        *(unsigned*)loading.contents=liquidLoading;
        loadingFlag=loading;
        for(unsigned a=0;a<3;++a){size_t bytes=4ul*(N+(a==0))*(N+(a==1))*(K+(a==2));
            vel[a]=alloc(bytes);next[a]=alloc(bytes);}
        q=alloc(4*cells);theta=alloc(4*cells);newQ=alloc(4*cells);newTheta=alloc(4*cells);
        b=alloc(4*cells);l=alloc(4*cells);curl=alloc(16*cells);profile=alloc(16*K);
        for(unsigned k=0;k<K;++k){
            double z=(k+.5)*dz;
            double T=288.15-.0065*std::min(z,8000.)+.0065*std::max(z-8000.,0.);
            // Sensitivity run: warm the environment above 1 km by 2 K/km up to the inversion.
            if(stableLayer)T+=.002*std::clamp(z-1000.,0.,7000.);
            double isa=288.15-.0065*z,p=101325*std::pow(isa/288.15,5.2561);
            double exner=std::pow(p/101325,287./1004);
            ((simd_float4*)profile.contents)[k]=simd_float4{float(T),float(exner),float(p),0};
            for(unsigned j=0;j<N;++j)for(unsigned i=0;i<N;++i){
                size_t h=i+N*j,idx=h+N*N*k;
                ((float*)theta.contents)[idx]=T/exner;
                // Horizontally uniform unsaturated background. Projection balances its mean buoyancy.
                ((float*)q.contents)[idx]=.54*saturation(T,p);
                initial+=((float*)q.contents)[idx];
                if(k==0 && !freeCase){
                    float x=(i+.5f)/N,y=(j+.5f)/N;
                    heat[h]=288.15f+2.2f*(1+1.5f*(2*terrain(x,y,42)-1));
                    vapor[h]=.54f*saturation(heat[h],101325)*(1+.14f*(2*terrain(x,y,73)-1));
                }
            }
        }
        state=gpu.pipeline(@"stormState");mom=gpu.pipeline(@"thermalMomentum");adv=gpu.pipeline(@"thermalScalar");
        vort=gpu.pipeline(@"stormCurl");conf=gpu.pipeline(@"stormConfine");
    }
    Buffer capAir, nextCapAir;
    void setupFree(bool capped){
        if(capped){capAir=alloc(4*cells);nextCapAir=alloc(4*cells);}
        mom=gpu.pipeline(@"freeMomentum");adv=gpu.pipeline(@"freeScalar");
        mixing=gpu.pipeline(@"freeViscosity");viscosity=alloc(cells*sizeof(float));
        initial=0;
        for(unsigned k=0;k<K;++k){
            auto &env=((simd_float4*)profile.contents)[k];
            float z=(k+.5f)*dz;
            float th=289+.001f*z+.004f*std::max(0.f,z-900)+.008f*std::max(0.f,z-1800);
            float qt=std::min(.0102f,.90f*float(saturation(th*env.y,env.z)));
            if(capped)th+=7.f*std::clamp((z-1150.f)/200.f,0.f,1.f);
            env.x=th*env.y;
            env.w=9.81f*((1+qt*(28.96f/18.02f))/(1+qt)-1);
            for(unsigned j=0;j<N;++j)for(unsigned i=0;i<N;++i){
                unsigned h=i+j*N,a=h+k*N*N;
                if(capped)((float*)capAir.contents)[a]=z>=1150;
                ((float*)theta.contents)[a]=th;((float*)q.contents)[a]=qt;initial+=qt;
                if(k==0){
                    float x=(i+.5f)*dx-1280,y=(j+.5f)*dx-1280;
                    // Slightly asymmetric contiguous patch, no cloud-volume perturbation.
                    float patch=std::exp(-std::pow((x+70*std::sin(y/270))/460,2.f)-std::pow(y/340,2.f));
                    heat[h]=.32f*patch;vapor[h]=.00012f*patch;
                }
            }
        }
    }
    void setupBank(bool buoyant){
        struct Ellipsoid {double x,y,z,rx,ry,rz;};
        const Ellipsoid shapes[]={{1280,1280,840,1090,480,240},{1090,1320,1030,420,330,390},
            {930,1250,1220,210,240,220},{1430,1200,1060,340,260,250},{680,1210,990,240,220,180},
            {1840,1330,960,285,240,210}};
        std::fill(heat.begin(),heat.end(),0);std::fill(vapor.begin(),vapor.end(),0);
        initial=0;
        for(unsigned k=0;k<K;++k){
            auto env=((simd_float4*)profile.contents)[k];
            for(unsigned j=0;j<N;++j)for(unsigned i=0;i<N;++i){
                double x=(i+.5)*dx,y=(j+.5)*dx,z=(k+.5)*dz,r=10;
                for(auto e:shapes)r=std::min(r,std::sqrt(std::pow((x-e.x)/e.rx,2)+std::pow((y-e.y)/e.ry,2)+std::pow((z-e.z)/e.rz,2)));
                size_t h=i+N*(j+N*k);auto &water=((float*)q.contents)[h];
                if(r<1){
                    double weight=std::clamp((1-r)*9.,0.,1.);
                    double liquid=.0013*weight;
                    double anomaly=buoyant?4.*weight*std::exp(-.5*(std::pow((x-1520)/125,2)+std::pow((y-1200)/140,2)+std::pow((z-1170)/160,2))):0.;
                    double T=env.x;
                    for(int it=0;it<8;++it){
                        double rv=saturation(T,env.z);
                        T=env.x*(1+env.w/9.81)*(1+rv+liquid)/(1+rv*(28.96/18.02))+anomaly;
                    }
                    water=saturation(T,env.z)+liquid;
                    ((float*)theta.contents)[h]=(T-2490*liquid)/env.y;
                }
                initial+=water;
            }
        }
        auto cmd=[gpu.queue commandBuffer];pass(cmd,state,{theta,q,profile,b,l,loadingFlag});Compute::finish(cmd);
    }
    std::vector<double> pulseCos,pulseSin;
    std::vector<double> shoulderFlux;
    void setupShoulder(){
        shoulderFlux.resize(N*N);
        double weight=0,total=0;
        for(unsigned j=0;j<N;++j)for(unsigned i=0;i<N;++i){
            unsigned h=i+N*j;
            double x=((i+.5)*dx-1490)/150,y=((j+.5)*dx-1190)/150;
            shoulderFlux[h]=std::exp(-.5*(x*x+y*y));
            weight+=shoulderFlux[h];total+=heat[h];
        }
        for(double &value:shoulderFlux)value*=total/weight;
    }
    void setupGroundPulses(){
        // Blend three offset phases spatially, then remove the flux-weighted
        // mean. The total flux is constant and each cell retains its cycle mean.
        pulseCos.resize(N*N);pulseSin.resize(N*N);
        const float px[]={-270,240,80},py[]={-90,-110,220};
        double total=0,meanC=0,meanS=0;
        for(unsigned j=0;j<N;++j)for(unsigned i=0;i<N;++i){
            unsigned h=i+j*N;
            double x=(i+.5)*dx-1280,y=(j+.5)*dx-1280,sum=0;
            for(int m=0;m<3;++m){
                double weight=std::exp(-(std::pow(x-px[m],2)+std::pow(y-py[m],2))/(2*150.*150.));
                pulseCos[h]+=weight*std::cos(2*M_PI*m/3);pulseSin[h]+=weight*std::sin(2*M_PI*m/3);sum+=weight;
            }
            pulseCos[h]/=sum;pulseSin[h]/=sum;
            total+=heat[h];meanC+=heat[h]*pulseCos[h];meanS+=heat[h]*pulseSin[h];
        }
        double peak=0;
        for(unsigned h=0;h<N*N;++h){
            pulseCos[h]-=meanC/total;pulseSin[h]-=meanS/total;
            peak=std::max(peak,std::hypot(pulseCos[h],pulseSin[h]));
        }
        for(unsigned h=0;h<N*N;++h){pulseCos[h]*=.95/peak;pulseSin[h]*=.95/peak;}
    }
    // Curl of a horizontal vector potential sampled on MAC edges. The discrete
    // divergence cancels, including across the periodic boundaries.
    void seedBoundaryLayer(bool localShoulder=false){
        struct Mode {int x,y;float vertical,phase,orientation;};
        const Mode modes[]={{3,2,800,.4f,1.2f},{-2,4,650,1.7f,.3f},
            {5,1,480,2.8f,2.3f},{1,-6,540,.9f,1.9f},{-7,3,370,4.1f,.7f},
            {4,8,320,5.2f,2.8f},{9,-2,290,2.1f,1.4f}};
        std::vector<float> ax(N*N*(K+1)),ay(ax.size());
        for(unsigned k=1;k<K;++k){
            float z=k*dz;if(!localShoulder && z>=1450)break;
            float taper=std::pow(std::sin(M_PI*z/1450),2);
            for(unsigned j=0;j<N;++j)for(unsigned i=0;i<N;++i){
                unsigned h=i+N*(j+N*k);
                float envelope=taper;
                if(localShoulder){
                    float rx=(i*dx-1520)/310,ry=(j*dx-1200)/280,rz=(z-1200)/230;
                    envelope=std::exp(-.5f*(rx*rx+ry*ry+rz*rz));
                    if(envelope<.0001f)continue;
                }
                for(const auto &m:modes){
                    float phase=2*M_PI*((m.x*float(i)+m.y*float(j))/N+z/m.vertical)+m.phase;
                    if(localShoulder)phase=2*(phase-m.phase)+m.phase;
                    float frequency=localShoulder?2:1;
                    float amplitude=(localShoulder?40.f:16.f)*envelope;
                    ax[h]+=amplitude*std::cos(m.orientation)*std::sin(phase+frequency*M_PI*m.x/N);
                    ay[h]+=amplitude*std::sin(m.orientation)*std::sin(phase+frequency*M_PI*m.y/N);
                }
            }
        }
        auto u=(float*)vel[0].contents,v=(float*)vel[1].contents,w=(float*)vel[2].contents;
        for(unsigned k=0;k<K;++k)for(unsigned j=0;j<N;++j)for(unsigned i=0;i<N;++i){
            unsigned h=i+N*(j+N*k);
            u[i+(N+1)*(j+N*k)]=-(ay[h+N*N]-ay[h])/dz;
            v[i+N*(j+(N+1)*k)]=(ax[h+N*N]-ax[h])/dz;
            w[h]=((ay[(i+1)%N+N*(j+N*k)]-ay[h])-(ax[i+N*((j+1)%N+N*k)]-ax[h]))/dx;
            if(i==0)u[N+(N+1)*(j+N*k)]=u[(N+1)*(j+N*k)];
            if(j==0)v[i+N*(N+(N+1)*k)]=v[i+N*(N+1)*k];
        }
    }
    void pass(id<MTLCommandBuffer> c,id<MTLComputePipelineState> p,std::initializer_list<Buffer> fields,int a=-1){
        auto e=[c computeCommandEncoder];[e setComputePipelineState:p];[e setBytes:&g length:sizeof(g) atIndex:0];
        unsigned slot=1;for(auto f:fields)[e setBuffer:f offset:0 atIndex:slot++];
        auto n=g.size;if(a>=0){[e setBytes:&a length:4 atIndex:slot];n[a]++;}
        [e dispatchThreads:MTLSizeMake(n.x,n.y,n.z) threadsPerThreadgroup:MTLSizeMake(4,4,4)];[e endEncoding];
    }
    bool guided=false;
    std::vector<float> target, integral, previousLiquid;
    void setupShot(bool feedback,bool clustered=false) {
        guided=feedback;
        target.resize(N*N);
        integral.resize(N*N);
        previousLiquid.resize(cells);
        // Broad upper outline hand-traced on the 500 x 281 reference preview.
        constexpr float px[]={102,145,175,198,218,242,285,330,368,400};
        constexpr float py[]={190,149,98,86,57,44,54,53,62,85};
        initial=0;
        for(unsigned j=0;j<N;++j)for(unsigned i=0;i<N;++i){
            unsigned h=i+N*j;
            float x=(i+.5f)*500/N, y=(j+.5f-N*.5f)/13;
            float base=1100, top=base;
            for(int a=1;a<10;++a)if(x>=px[a-1]&&x<=px[a]){
                float t=(x-px[a-1])/(px[a]-px[a-1]);
                top=(281-(py[a-1]+t*(py[a]-py[a-1])))*9.6f+600;
            }
            target[h]=base+(top-base)*std::sqrt(std::max(0.f,1-y*y));
            float plume=std::exp(-std::pow((x-245)/95,2.f)-y*y*1.7f);
            plume*=.7f+.6f*terrain(x/500,(j+.5f)/N,42);
            heat[h]=288.15f+3*plume;
            vapor[h]=(.79f+.19f*plume)*saturation(heat[h],101325);
            for(unsigned k=0;k<K;++k){
                auto env=((simd_float4*)profile.contents)[k];
                float z=(k+.5f)*dz;
                float pulse=plume*std::exp(-std::pow((z-650)/380,2.f));
                if(clustered){
                    // Stagger the initial warm, moist thermals in all three dimensions.
                    auto bubble=[&](float x0,float y0,float z0){
                        float rx=(x-x0)/44,ry=(j+.5f-y0)/6,rz=(z-z0)/380;
                        return std::exp(-rx*rx-ry*ry-rz*rz);
                    };
                    pulse=plume*(bubble(200,28,580)+bubble(251,35,750)+bubble(302,30,650));
                }
                unsigned a=h+k*N*N;
                ((float*)theta.contents)[a]+=1.8f*pulse;
                float ambient=.79f*saturation(env.x,env.z);
                ((simd_float4*)profile.contents)[k].w=9.81f*((1+ambient*(28.96f/18.02f))/(1+ambient)-1);
                float water=(.79f+.20f*pulse)*saturation(env.x,env.z);
                ((float*)q.contents)[a]=water; initial+=water;
            }
        }
    }
    // Periodic, normalized Gaussian smoothing preserves each surface target's mean.
    void broadenSurface(float sigmaMetres){
        for(auto *field:{&heat,&vapor}){
            for(int axis=0;axis<2;++axis){
                auto previous=*field;
                for(int y=0;y<int(N);++y)for(int x=0;x<int(N);++x){
                    double sum=0,weight=0;
                    for(int offset=-int(N)/2;offset<int(N)/2;++offset){
                        double kernel=std::exp(-.5*std::pow(offset*dx/sigmaMetres,2));
                        int i=(x+(axis==0?offset:0)+int(N))%int(N);
                        int j=(y+(axis==1?offset:0)+int(N))%int(N);
                        sum+=kernel*previous[i+N*j];weight+=kernel;
                    }
                    (*field)[x+N*y]=sum/weight;
                }
            }
        }
    }
    void guide(float dt) {
        auto liquid=(float*)l.contents, water=(float*)q.contents, th=(float*)theta.contents;
        for(unsigned h=0;h<N*N;++h){
            if(target[h]<=1100)continue;
            float cap=1100;
            for(unsigned k=0;k<K;++k)if(liquid[h+k*N*N]>1e-5f)cap=std::max(cap,(k+.5f)*dz);
            float error=std::clamp((target[h]-cap)/1500.f,-1.f,1.f);
            integral[h]=std::clamp(integral[h]+dt*error,-300.f,300.f);
            float gain=std::clamp(error+.001f*integral[h],-1.f,1.f);
            for(unsigned k=1;k<K;++k){
                unsigned a=h+k*N*N;
                float z=(k+.5f)*dz;
                float add=dt*2e-6f*std::max(0.f,error)*std::exp(-std::pow((z-cap)/250,2.f));
                float before=water[a]; water[a]+=add; exchange+=water[a]-before;
                float condensed=std::max(0.f,liquid[a]-previousLiquid[a]);
                th[a]+=gain*1800*condensed;
                previousLiquid[a]=liquid[a];
            }
        }
    }
    Buffer pyroHeat;
    id<MTLComputePipelineState> pyroSource;
    fs::path diagnosticDirectory;
    std::array<Buffer,2> passive{},passiveNext{};
    void advance(double end,bool confined){
        while(time<end-1e-6){@autoreleasepool{
            double rate=0;
            for(int a=0;a<3;++a){auto v=(float*)vel[a].contents;float peak=0;
                for(size_t i=0;i<vel[a].length/4;++i)peak=std::max(peak,std::abs(v[i]));
                rate+=g.inv[a]*peak;}
            double stepLimit=std::min(4.,.55/(.005+rate));
            double remaining=end-time,dt=std::min(remaining,stepLimit);
            // Avoid a tiny diagnostic landing step amplifying float divergence roundoff.
            if((pyroHeat || !shoulderFlux.empty()) && time>=500 && remaining>stepLimit && remaining<1.05*stepLimit)
                dt=.5*remaining;
            g.inv.w=1/dt;
            if(freeCase){
                double phase=2*M_PI*(time+.5*dt)/240.;
                double c=std::cos(phase),sn=std::sin(phase);
                double blend=0,elapsed=time+.5*dt-500;
                if(!shoulderFlux.empty() && elapsed>0 && elapsed<300)
                    blend=.45*std::pow(std::sin(M_PI*elapsed/300),2);
                for(unsigned h=0;h<N*N;++h){
                    auto &water=((float*)q.contents)[h];float old=water;
                    double scale=pulseCos.empty()?1.:1.+c*pulseCos[h]+sn*pulseSin[h];
                    double heatFlux=heat[h]*scale,waterFlux=vapor[h]*scale;
                    if(blend>0){
                        heatFlux=(1-blend)*heatFlux+blend*shoulderFlux[h];
                        waterFlux=(1-blend)*waterFlux+blend*shoulderFlux[h]*(.00012/.32);
                    }
                    if(pyroHeat)((float*)pyroHeat.contents)[h]=heatFlux;
                    water+=waterFlux*dt/dz;exchange+=water-old;
                    ((float*)theta.contents)[h]+=heatFlux*dt/dz;
                }
            }else for(unsigned h=0;h<N*N;++h){auto &qt=((float*)q.contents)[h];exchange+=vapor[h]-qt;qt=vapor[h];((float*)theta.contents)[h]=heat[h];}
            if(guided)guide(dt);
            auto c=[gpu.queue commandBuffer];pass(c,state,{theta,q,profile,b,l,loadingFlag});
            if(freeCase)pass(c,mixing,{vel[0],vel[1],vel[2],viscosity});
            if(confined)pass(c,vort,{vel[0],vel[1],vel[2],curl});
            for(int a=0;a<3;++a){if(freeCase)pass(c,mom,{vel[0],vel[1],vel[2],b,viscosity,next[a]},a);
                else pass(c,mom,{vel[0],vel[1],vel[2],b,next[a]},a);
                if(confined)pass(c,conf,{curl,next[a]},a);}
            Compute::finish(c);
            if(pyroHeat && time>=500){
                auto sourceCommand=[gpu.queue commandBuffer];
                pass(sourceCommand,pyroSource,{pyroHeat,next[2]});
                Compute::finish(sourceCommand);
            }
            bool sample=!diagnosticDirectory.empty() && end>=900 && time+dt>=end-1e-6;
            std::array<std::vector<float>,2> predictor;
            Buffer transportedLiquid=nil;
            if(sample){
                for(unsigned a=0;a<2;++a){
                    auto f=(float*)next[a].contents;predictor[a].assign(f,f+next[a].length/4);
                }
                transportedLiquid=alloc(4*cells);
            }
            project(gpu,g,next);std::swap(vel,next);
            c=[gpu.queue commandBuffer];
            if(freeCase){
                pass(c,adv,{vel[0],vel[1],vel[2],q,viscosity,newQ});
                pass(c,adv,{vel[0],vel[1],vel[2],theta,viscosity,newTheta});
                for(int j=0;j<2;++j)if(passive[j])
                    pass(c,adv,{vel[0],vel[1],vel[2],passive[j],viscosity,passiveNext[j]});
                if(sample)pass(c,adv,{vel[0],vel[1],vel[2],l,viscosity,transportedLiquid});
                if(capAir){
                    pass(c,adv,{vel[0],vel[1],vel[2],capAir,viscosity,nextCapAir});
                    std::swap(capAir,nextCapAir);
                }
            }else {pass(c,adv,{vel[0],vel[1],vel[2],q,newQ});pass(c,adv,{vel[0],vel[1],vel[2],theta,newTheta});}
            std::swap(q,newQ);std::swap(theta,newTheta);pass(c,state,{theta,q,profile,b,l,loadingFlag});Compute::finish(c);
            for(int j=0;j<2;++j)if(passive[j]){
                float retain=std::exp(-dt/(j==0?10.:40.));
                auto carried=(float*)passiveNext[j].contents,equil=(float*)l.contents;
                for(size_t h=0;h<cells;++h)carried[h]=equil[h]+retain*std::max(0.f,carried[h]-equil[h]);
                std::swap(passive[j],passiveNext[j]);
                if(sample){
                    std::ofstream dump(diagnosticDirectory/("passive-"+std::to_string(j)+"-"+std::to_string(int(end))+".bin"),std::ios::binary);
                    dump.write((char*)(carried+40*N*N),40*N*N*sizeof(float));
                    if(!dump)throw std::runtime_error("passive output failed");
                }
            }
            if(sample){
                std::ofstream out(diagnosticDirectory/("flow-"+std::to_string(int(end))+".bin"),std::ios::binary);
                for(unsigned k=40;k<80;++k)for(unsigned j=0;j<N;++j)for(unsigned i=0;i<N;++i){
                    unsigned cell=i+N*(j+N*k),iu=i+(N+1)*(j+N*k),iv=i+N*(j+(N+1)*k);
                    auto u=(float*)vel[0].contents,v=(float*)vel[1].contents,w=(float*)vel[2].contents;
                    float ux=.5f*(u[iu]+u[iu+1]),vy=.5f*(v[iv]+v[iv+N]);
                    float ql=((float*)l.contents)[cell];
                    float values[]={ql,ux,vy,.5f*(w[cell]+w[cell+N*N]),
                        float((ux-.5f*(predictor[0][iu]+predictor[0][iu+1]))/dt),
                        float((vy-.5f*(predictor[1][iv]+predictor[1][iv+N]))/dt),
                        float((ql-((float*)transportedLiquid.contents)[cell])/dt),
                        ((float*)b.contents)[cell],((float*)capAir.contents)[cell]};
                    out.write((char*)values,sizeof(values));
                }
                if(!out)throw std::runtime_error("flow diagnostic write failed");
            }
            time+=dt;
        }}
    }
    // All fields needed to restart; deterministic terrain and profile come from this scene version.
    void checkpoint(fs::path path,bool write){
        std::fstream f(path, std::ios::binary|(write?std::ios::out:std::ios::in));
        auto field=[&](void* data,size_t len){if(write)f.write((char*)data,len);else f.read((char*)data,len);};
        uint32_t magic=0x53430101;field(&magic,4);
        if(magic!=0x53430101)throw std::runtime_error("incompatible checkpoint");
        field(&time,sizeof(time));field(&exchange,sizeof(exchange));field(&cx,sizeof(cx));field(&cy,sizeof(cy));
        for(auto v:{vel[0],vel[1],vel[2],theta,q})field(v.contents,v.length);
        if(!f)throw std::runtime_error("checkpoint I/O failed");
        if(!write){auto c=[gpu.queue commandBuffer];pass(c,state,{theta,q,profile,b,l,loadingFlag});Compute::finish(c);}
    }
    int cell(int x,int y,int k){return (x+int(N))%int(N)+N*((y+int(N))%int(N)+N*k);}
    float inspect(bool select){
        auto liquid=(float*)l.contents;double total=0;
        for(size_t i=0;i<cells;++i){
            float water=((float*)q.contents)[i];
            if(!(water>=0 && liquid[i]>=0 && liquid[i]<=water))throw std::runtime_error("invalid moist state");
            total+=water;
        }
        if(std::abs(total-initial-exchange)>2e-5*initial)throw std::runtime_error("water budget failed");
        // Pick the apex of the highest connected-looking patch, by its liquid column for ties.
        int top=-1;double best=-1;
        for(int j=0;j<int(N);++j)for(int i=0;i<int(N);++i){
            if(!select){int x=std::abs(i-cx),y=std::abs(j-cy);
                if(std::min(x,int(N)-x)>6 || std::min(y,int(N)-y)>6)continue;}
            int h=-1;double col=0;for(int k=0;k<int(K);++k){float ql=liquid[cell(i,j,k)];if(ql>1e-5)h=k;col+=ql;}
            if(h>top || (h==top && col>best)){top=h;best=col;if(select){cx=i;cy=j;}}
        }
        if(top<0)return 0;
        double zsum=0,m=0;
        for(int k=std::max(0,top-3);k<=top;++k)for(int y=-6;y<=6;++y)for(int x=-6;x<=6;++x){
            float ql=liquid[cell(cx+x,cy+y,k)];zsum+=ql*(k+.5)*dz;m+=ql;}
        return m?zsum/m:0;
    }
    void imageFrame(fs::path dir,int index,float height){
        Volume v{};constexpr int side=24;
        v.n[0]=v.n[1]=side;v.n[2]=K;v.spacing[0]=v.spacing[1]=dx;v.spacing[2]=dz;
        v.corner[0]=v.corner[1]=1000-side*dx/2;
        for(unsigned k=0;k<K;++k)for(int y=-side/2;y<side/2;++y)for(int x=-side/2;x<side/2;++x)
            v.density.push_back(((float*)l.contents)[cell(cx+x,cy+y,k)]*37.5f);
        render(v,(dir/("frame-"+std::to_string(index)+".pfm")).c_str(),5,height);
    }
};
int main(int argc,char**argv){@autoreleasepool{try{
    if(argc!=3)throw std::runtime_error("usage: storm_crown output-directory seed|off|on");
    fs::path root=argv[1];std::string mode=argv[2];fs::create_directories(root);
    bool broad=mode=="thermal-cluster-broad";
    bool loaded=broad || mode=="thermal-cluster-loaded";
    bool shoulder=mode=="free-shoulder";
    bool replay=mode=="free-passive";
    bool diagnostic=replay || shoulder || mode=="free-pulsed-flow";
    bool pyro=mode=="free-pyro";
    bool pulsed=pyro || diagnostic || mode=="free-pulsed";
    bool eddies=pulsed || mode=="free-capped-eddies";
    bool capped=eddies || mode=="free-capped";
    bool turbulentBank=mode=="bank-turbulent";
    bool fineBank=turbulentBank || mode=="bank-10m";
    bool extendedBank=fineBank || mode=="bank-20m";
    bool bank=extendedBank || mode=="bank-warm" || mode=="bank-neutral";
    unsigned freeN=fineBank?256:(bank || capped || mode=="free-128")?128:mode=="free-64"?64:0;
    Scene s(mode=="thermal-cluster-stable",loaded || freeN,freeN);
    const unsigned N=s.N,K=s.K;const float dx=s.dx,dz=s.dz;
    if(freeN){
        s.setupFree(capped);if(bank)s.setupBank(mode!="bank-neutral");if(eddies || turbulentBank)s.seedBoundaryLayer(turbulentBank);if(pulsed)s.setupGroundPulses();if(shoulder)s.setupShoulder();auto dir=root/mode;fs::create_directories(dir);
        if(pyro){s.pyroHeat=s.alloc(4*N*N);s.pyroSource=s.gpu.pipeline(@"pyroLift");}
        if(diagnostic)s.diagnosticDirectory=dir;
        if(replay)for(int j=0;j<2;++j){s.passive[j]=s.alloc(4*s.cells);s.passiveNext[j]=s.alloc(4*s.cells);}
        std::ofstream log(dir/"metrics.csv");log<<"seconds,top_m,max_w_mps,max_liquid_gkg\n";
        std::ofstream crown;
        if(capped){crown.open(dir/"crown.csv");crown<<"seconds,cloud_cells,mean_w,mean_b,mean_cap_air,edge_cap_air,core_cap_air\n";}
        for(int t=0;t<=(extendedBank?150:bank?60:capped?960:720);t+=(bank?5:20)){
            s.advance(t,false);s.inspect(true);
            auto liquid=(float*)s.l.contents,w=(float*)s.vel[2].contents;
            std::vector<float> field(N*K);float top=0;
            for(unsigned k=0;k<K;++k)for(unsigned j=0;j<N;++j)for(unsigned i=0;i<N;++i){
                float val=liquid[i+N*(j+N*k)];auto &pixel=field[i+N*k];pixel=std::max(pixel,val);
                if(val>1e-5)top=(k+.5f)*dz;
            }
            if(bank && (!extendedBank || t%15==0)){
                std::ofstream volume(dir/("bank-"+std::to_string(t)+".f32"),std::ios::binary);
                volume.write((char*)(liquid+unsigned(500/dz)*N*N),unsigned((extendedBank?1700:1200)/dz)*N*N*sizeof(float));
                if(!volume)throw std::runtime_error("bank field write failed");
            }
            if(capped){
                double ws=0,bs=0,tr[2]={};unsigned counts[2]={};
                auto tracer=(float*)s.capAir.contents,buoyancy=(float*)s.b.contents;
                for(int k=1;k<int(K)-1;++k)if((k+.5f)*dz>=top-240)
                for(int j=0;j<int(N);++j)for(int i=0;i<int(N);++i){
                    int h=s.cell(i,j,k);if(liquid[h]<=1e-5f)continue;
                    bool edge=false;
                    for(int sign:{-1,1})edge|=liquid[s.cell(i+sign,j,k)]<=1e-5f ||
                        liquid[s.cell(i,j+sign,k)]<=1e-5f || liquid[s.cell(i,j,k+sign)]<=1e-5f;
                    counts[edge]++;tr[edge]+=tracer[h];ws+=.5*(w[h]+w[h+N*N]);bs+=buoyancy[h];
                }
                unsigned count=counts[0]+counts[1];
                crown<<t<<','<<count<<','<<ws/std::max(count,1u)<<','<<bs/std::max(count,1u)<<','
                     <<(tr[0]+tr[1])/std::max(count,1u)<<','<<tr[1]/std::max(counts[1],1u)<<','
                     <<tr[0]/std::max(counts[0],1u)<<std::endl;
            }
            std::ofstream out(dir/("liquid-"+std::to_string(t)+".f32"),std::ios::binary);
            out.write((char*)field.data(),field.size()*sizeof(float));
            log<<t<<','<<top<<','<<*std::max_element(w,w+N*N*(K+1))<<','<<1000*(*std::max_element(field.begin(),field.end()))<<std::endl;
            if(!out || !log)throw std::runtime_error("free-convection output failed");
        }
        return 0;
    }
    auto cp=root/"turret.bin";
    if(mode=="thermal-single" || mode=="thermal-cluster" || mode=="thermal-cluster-stable" || loaded){
        s.setupShot(false,mode!="thermal-single");
        if(broad)s.broadenSurface(750);
        auto dir=root/mode;fs::create_directories(dir);
        std::ofstream heights(dir/"tops.csv");
        heights<<"time_s,x_m,top_m\n";
        for(int frame=0;frame<=36;++frame){
            s.advance(frame*20,false);s.inspect(true);
            auto liquid=(float*)s.l.contents;
            if(frame==12 || frame==24 || frame==36){
                std::ofstream snapshot(dir/("state-"+std::to_string(frame*20)+".bin"),std::ios::binary);
                for(auto field:{s.profile,s.theta,s.q,s.l,s.b,s.vel[2]})
                    snapshot.write((const char*)field.contents,field.length);
                if(!snapshot)throw std::runtime_error("state snapshot write failed");
            }
            std::ofstream out(dir/("liquid-"+std::to_string(frame)+".f32"),std::ios::binary);
            for(unsigned k=0;k<K;++k)for(unsigned i=0;i<N;++i){
                float peak=0;
                for(unsigned j=0;j<N;++j)peak=std::max(peak,liquid[s.cell(i,j,k)]);
                out.write(reinterpret_cast<const char*>(&peak),sizeof(peak));
            }
            for(unsigned i=0;i<N;++i){
                float top=0;
                for(unsigned k=0;k<K;++k)for(unsigned j=0;j<N;++j)
                    if(liquid[s.cell(i,j,k)]>1e-5f)top=(k+.5f)*dz;
                heights<<s.time<<','<<(i+.5f)*dx<<','<<top<<'\n';
            }
            if(!out || !heights)throw std::runtime_error("field output failed");
        }
        return 0;
    }
    if(mode=="shot-off" || mode=="shot-on"){
        s.setupShot(mode=="shot-on");auto dir=root/mode;fs::create_directories(dir);
        for(int frame=0;frame<=36;++frame){
            s.advance(frame*20,false);s.inspect(true);
            Volume v{};v.n[0]=v.n[1]=N;v.n[2]=40;
            v.spacing[0]=v.spacing[1]=dx;v.spacing[2]=dz;
            auto liquid=(float*)s.l.contents;
            v.density.assign(liquid,liquid+N*N*40);
            for(float &value:v.density)value*=37.5f;
            render(v,(dir/("frame-"+std::to_string(frame)+".pfm")).c_str(),7,0);
        }
        return 0;
    }
    if(mode=="seed"){
        for(int t=30;t<=7200;t+=30){
            s.advance(t,false);float z=s.inspect(true);
            if(t%300==0)std::cout<<"spinup "<<t<<" cap "<<z<<std::endl;
            if(z>1600){s.checkpoint(cp,true);std::cout<<"checkpoint "<<t<<" at "<<s.cx<<","<<s.cy<<std::endl;return 0;}
        } throw std::runtime_error("no qualifying turret within spinup");
    }
    if(mode!="off"&&mode!="on")throw std::runtime_error("invalid branch");
    s.checkpoint(cp,false);double start=s.time;auto dir=root/mode;fs::create_directories(dir);
    std::ofstream log(dir/"crown.csv");log<<"elapsed_s,cap_m,camera_m\n";
    std::ifstream control;
    if(mode=="on"){control.open(root/"off/crown.csv");std::string header;std::getline(control,header);}
    for(int i=0;i<=30;++i){
        s.advance(start+i*8,mode=="on");float z=s.inspect(false),camera=z;
        if(mode=="on"){int sec;float other;char comma;
            if(!(control>>sec>>comma>>other>>comma>>camera)||sec!=i*8)throw std::runtime_error("missing control camera track");}
        if(!(camera>0))throw std::runtime_error("lost crown");
        log<<i*8<<','<<std::setprecision(10)<<z<<','<<camera<<std::endl;
        s.imageFrame(dir,i,camera);
    }
    return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 1;}}}
