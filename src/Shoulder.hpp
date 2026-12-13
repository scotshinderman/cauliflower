#pragma once
#include "Projection.hpp"
#include <filesystem>
#include <fstream>
#include <cmath>
#include <algorithm>
#include <iomanip>

// The original 1536 m cube supports coarse hybrid snapshots. Native trials
// may instead pass a different width and a separate count of Z layers.
struct Shoulder {
    using Buffer=id<MTLBuffer>;
    static constexpr unsigned coarse=96, snapshotCells=coarse*coarse*coarse;
    const unsigned n,cells;
    const float dx,duration;
    const bool limited,seeded;
    GridLevel grid;
    Buffer viscosity=nil;
    id<MTLComputePipelineState> mixing;
    Compute gpu{@PRESSURE_SHADER};
    id<MTLComputePipelineState> momentum=gpu.pipeline(@"thermalMomentum");
    id<MTLComputePipelineState> scalar=gpu.pipeline(@"thermalScalar");
    std::array<Buffer,3> faces,next;
    Buffer buoyancy,cloud,bNext,cNext,history;
    std::ofstream log;
    float peakBuoyancy;
    bool moist;
    static constexpr float liquidScale=.001f;
    Buffer water,theta,waterNext,thetaNext,liquid,transportedLiquid;
    id<MTLComputePipelineState> adjust;
    double condensed=0,evaporated=0;
    std::ofstream budget,liquidTops;
    float time=0;
    // Material masks follow the projected flow, including before activation.
    // The finite acceleration pulses never write liquid, heat or velocity.
    struct Pulse { float x,y,z,radius,start,length,peak; };
    std::array<Pulse,4> pulses{{
        {1316,832,1184,68,0,36,.36f}, {1444,880,1160,64,12,34,.40f},
        {1372,948,1144,56,24,32,.44f}, {1392,784,1176,48,36,28,.48f}
    }};
    int experiment;
    std::array<Buffer,4> masks{};
    id<MTLComputePipelineState> force;
    void addPulses(id<MTLCommandBuffer> cmd,float dt) {
        simd_float4 weights={};
        for(int k=0;k<4;++k) {
            auto p=pulses[k];
            float phase=(time+.5f*dt-p.start)/p.length;
            if(phase>0 && phase<1) {
                float a=std::sin(3.14159265f*phase);
                weights[k]=p.peak*a*a;
            }
        }
        auto enc=[cmd computeCommandEncoder];
        [enc setComputePipelineState:force];
        [enc setBuffer:buoyancy offset:0 atIndex:0];
        for(int k=0;k<4;++k) [enc setBuffer:masks[k] offset:0 atIndex:k+1];
        [enc setBytes:&weights length:sizeof(weights) atIndex:5];
        [enc dispatchThreads:MTLSizeMake(cells,1,1) threadsPerThreadgroup:MTLSizeMake(256,1,1)];
        [enc endEncoding];
    }
    Buffer allocate(size_t bytes) {
        auto buffer=[gpu.device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        if(!buffer) throw std::runtime_error("shoulder allocation failed");
        return buffer;
    }
    Shoulder(const std::filesystem::path &dest,float strength,bool useMoisture,
             bool highOrder=false,unsigned resolution=96,bool study=false,bool seedEddies=false,int pulse=0,float width=1536.f,bool snapshots=true,unsigned height=0):
        n(resolution),cells(n*n*(height?height:n)),dx(width/n),duration(study?150.f:72.f),limited(highOrder),seeded(seedEddies),
        grid{{n,n,height?height:n,1},{1/dx,1/dx,1/dx,1}},
        peakBuoyancy(strength),moist(useMoisture),experiment(pulse) {
        if(height && snapshots) throw std::runtime_error("tall grids require native output");
        if(experiment) {
            force=gpu.pipeline(@"pulseBuoyancy");
            for(auto &m:masks) m=allocate(4*cells);
            if(experiment==2) for(auto &p:pulses) p.start=0;
            if(experiment==3) {
                pulses={{{1284,828,1176,58,0,36,.46f},{1444,804,1144,54,9,34,.48f},
                         {1372,948,1144,56,18,34,.48f},{1356,868,1212,40,30,28,.52f}}};
            }
        }
        if(snapshots) log.open(dest/"feedback.csv");
        if(snapshots && !log) throw std::runtime_error("cannot write feedback.csv");
        for(int a=0;a<3;++a) {
            faces[a]=allocate(4*(cells+(a==2?n*n:cells/n)));
            next[a]=allocate(faces[a].length);
        }
        buoyancy=allocate(4*cells);
        cloud=allocate(4*cells);
        bNext=allocate(4*cells);
        cNext=allocate(4*cells);
        if(moist) {
            adjust=gpu.pipeline(@"adjustMoist");
            water=allocate(4*cells);
            theta=allocate(4*cells);
            waterNext=allocate(4*cells);
            thetaNext=allocate(4*cells);
            liquid=allocate(4*cells);
            if(!height) transportedLiquid=allocate(4*cells);
            if(snapshots){
                budget.open(dest/"water.csv");
                liquidTops.open(dest/"liquid-tops.f32",std::ios::binary);
                if(!budget || !liquidTops) throw std::runtime_error("cannot write water.csv");
                budget<<std::setprecision(12)<<"frame,water_sum,thetaL_sum,liquid_sum,condensed_sum,evaporated_sum,min_liquid,min_vapor\n";
            }
        }
        if(limited) {
            momentum=gpu.pipeline(@"freeMomentum");
            scalar=gpu.pipeline(@"freeScalar");
            mixing=gpu.pipeline(@"freeViscosity");
            viscosity=allocate(4*cells);
        }
        if(snapshots) history=allocate((study?31:25)*snapshotCells*sizeof(simd_float4));
        if(snapshots) log<<"frame,seconds,peak_updraft,peak_downdraft,cloud_mass_cells,mixed_rising_cells,peak_divergence\n";
    }
    // Divergence-free plane waves before windowing. The startup projection
    // removes divergence from the envelope and the staggered sampling.
    static simd_float3 eddies(simd_float3 q) {
        simd_float3 wind={};
        for(int i=0;i<18;++i) {
            float angle=2.399963f*i;
            float z=(i%6-2.5f)/3.f;
            float horizontal=std::sqrt(1-z*z);
            simd_float3 k={horizontal*std::cos(angle),horizontal*std::sin(angle),z};
            simd_float3 direction=simd_normalize(simd_cross(k,simd_make_float3(-std::sin(angle),std::cos(angle),.45f)));
            float scale=std::exp2(float(i/6));
            float phase=simd_dot(k,q)*(.016f*scale)+i*i*.71f;
            wind+=direction*(1.18f/std::sqrt(scale)*std::sin(phase));
        }
        return wind;
    }
    void initialize(Buffer initial) {
        auto sdf=static_cast<simd_float2*>(initial.contents);
        for(unsigned z=0;z<n;++z) for(unsigned y=0;y<n;++y) for(unsigned x=0;x<n;++x) {
            unsigned i=x+n*(y+n*z);
            float fraction=0;
            unsigned stride=192/n;
            for(unsigned k=0;k<stride;++k) for(unsigned j=0;j<stride;++j) for(unsigned l=0;l<stride;++l) {
                unsigned ix=80+stride*x+l,iy=stride*y+j,iz=40+stride*z+k;
                if(ix<256 && iz<216)
                    fraction+=std::clamp(.5f-sdf[ix+256*(iy+200*iz)].x/16.f,0.f,1.f);
            }
            fraction/=stride*stride*stride;
            simd_float3 q={640.f+dx*(x+.5f)-1410,dx*(y+.5f)-915,320.f+dx*(z+.5f)-1070};
            simd_float3 r=q/simd_make_float3(230,245,180);
            float envelope=std::exp(-simd_dot(r,r));
            simd_float3 perturbation={};
            if(seeded) perturbation=eddies(q)*std::exp(-.47f*simd_dot(r,r));
            if(experiment && fraction>0) {
                for(int k=0;k<4;++k) {
                    auto p=pulses[k];
                    simd_float3 d=(q+simd_make_float3(1410-p.x,915-p.y,1070-p.z))/p.radius;
                    static_cast<float*>(masks[k].contents)[i]=fraction*std::exp(-simd_dot(d,d));
                }
            }
            float acceleration=peakBuoyancy*envelope+.027f*perturbation.z;
            static_cast<float*>(cloud.contents)[i]=fraction;
            static_cast<float*>(buoyancy.contents)[i]=acceleration*fraction;
            if(moist) {
                // Match the dry control's initial virtual buoyancy including liquid loading.
                float sat=.016f*std::exp(-(z+.5f)*dx/1500.f);
                float ql=liquidScale*fraction;
                float ambient=.83f*sat;
                float desired=acceleration*fraction/9.81f;
                float temperature=300.f*desired;
                float vapor=ambient;
                if(ql>0) {
                    for(int iteration=0;iteration<5;++iteration) {
                        vapor=sat*std::exp(.06f*temperature);
                        float error=temperature/300.f+.61f*(vapor-ambient)-ql-desired;
                        temperature-=error/(1.f/300.f+.61f*.06f*vapor);
                    }
                    vapor=sat*std::exp(.06f*temperature);
                }
                static_cast<float*>(water.contents)[i]=vapor+ql;
                static_cast<float*>(theta.contents)[i]=temperature-2490.f*ql;
                static_cast<float*>(liquid.contents)[i]=ql;
            }
            // One broad toroidal circulation at startup. Projection balances the
            // asymmetric perturbations and the sampled face locations.
            float radial=r.x*r.x+r.y*r.y;
            simd_float3 v={q.x*q.z/(180*180),q.y*q.z/(180*180),1-radial};
            v*=5.4f*envelope;
            v+=envelope*simd_make_float3(.85f*sin(q.y*.043f),.8f*cos(q.z*.036f),
                    1.3f*sin(q.x*.031f+q.y*.018f)+.9f*cos(q.y*.049f-q.x*.014f));
            v+=perturbation;
            static_cast<float*>(faces[0].contents)[x+(n+1)*(y+n*z)]=x?v.x:0;
            static_cast<float*>(faces[1].contents)[x+n*(y+(n+1)*z)]=y?v.y:0;
            static_cast<float*>(faces[2].contents)[i]=z?v.z:0;
        }
        project(gpu,grid,faces);
    }
    void pass(id<MTLCommandBuffer> cmd,id<MTLComputePipelineState> pipe,Buffer source,Buffer target,int axis=-1) {
        auto enc=[cmd computeCommandEncoder];
        [enc setComputePipelineState:pipe];
        [enc setBytes:&grid length:sizeof(grid) atIndex:0];
        for(int a=0;a<3;++a) [enc setBuffer:faces[a] offset:0 atIndex:a+1];
        [enc setBuffer:source offset:0 atIndex:4];
        unsigned slot=5;
        if(limited && target) [enc setBuffer:viscosity offset:0 atIndex:slot++];
        if(target) [enc setBuffer:target offset:0 atIndex:slot++];
        auto size=grid.size;
        if(axis>=0) {
            [enc setBytes:&axis length:4 atIndex:slot];
            ++size[axis];
        }
        [enc dispatchThreads:MTLSizeMake(size.x,size.y,size.z) threadsPerThreadgroup:MTLSizeMake(8,4,4)];
        [enc endEncoding];
    }
    void moistStep(id<MTLCommandBuffer> cmd) {
        pass(cmd,scalar,theta,thetaNext);
        pass(cmd,scalar,water,waterNext);
        if(transportedLiquid)pass(cmd,scalar,liquid,transportedLiquid);
        auto enc=[cmd computeCommandEncoder];
        [enc setComputePipelineState:adjust];
        [enc setBytes:&grid length:sizeof(grid) atIndex:0];
        unsigned slot=1;
        for(auto buffer:{thetaNext,waterNext,buoyancy,liquid})
            [enc setBuffer:buffer offset:0 atIndex:slot++];
        [enc dispatchThreads:MTLSizeMake(n,n,grid.size.z) threadsPerThreadgroup:MTLSizeMake(8,4,4)];
        [enc endEncoding];
        std::swap(theta,thetaNext);
        std::swap(water,waterNext);
    }
    void waterBudget(int frame) {
        auto qt=static_cast<float*>(water.contents);
        auto ql=static_cast<float*>(liquid.contents);
        auto th=static_cast<float*>(theta.contents);
        // Save column heights directly from the moist solve, before rendering.
        std::vector<float> tops(n*n);
        double total=0,heat=0,cloudWater=0;
        float minLiquid=1,minVapor=1;
        for(unsigned i=0;i<cells;++i) {
            if(ql[i]>=.0001f) tops[i%(n*n)]=320.f+dx*(i/(n*n)+.5f);
            total+=qt[i];
            heat+=th[i];
            cloudWater+=ql[i];
            minLiquid=std::min(minLiquid,ql[i]);
            minVapor=std::min(minVapor,qt[i]-ql[i]);
        }
        if(!std::isfinite(total+heat+cloudWater) || minLiquid<0 || minVapor<0)
            throw std::runtime_error("invalid moist state");
        liquidTops.write(reinterpret_cast<const char*>(tops.data()),tops.size()*sizeof(float));
        if(!liquidTops) throw std::runtime_error("cannot write liquid heights");
        budget<<frame<<','<<total<<','<<heat<<','<<cloudWater<<','<<condensed<<','
              <<evaporated<<','<<minLiquid<<','<<minVapor<<std::endl;
    }
    // Advance the native grid independently of coarse visualization history.
    ProjectionStats step(float dt) {
        return advanceWith(dt,[&]{return project(gpu,grid,next);});
    }
    template<typename Project> auto advanceWith(float dt,Project projectNext) -> decltype(projectNext()) {
        grid.inv.w=1/dt;
        auto cmd=[gpu.queue commandBuffer];
        if(experiment) addPulses(cmd,dt);
        if(limited) pass(cmd,mixing,viscosity,nil);
        for(int a=0;a<3;++a) pass(cmd,momentum,buoyancy,next[a],a);
        Compute::finish(cmd);
        auto stats=projectNext();

        faces.swap(next);
        cmd=[gpu.queue commandBuffer];
        if(moist) moistStep(cmd);
        else pass(cmd,scalar,buoyancy,bNext);
        if(experiment) for(int k=0;k<4;++k) {
            if(time>=pulses[k].start+pulses[k].length) continue;
            pass(cmd,scalar,masks[k],bNext);
            std::swap(masks[k],bNext);
        }
        pass(cmd,scalar,cloud,cNext);
        Compute::finish(cmd);
        if(moist && transportedLiquid) {
            auto before=static_cast<float*>(transportedLiquid.contents);
            auto after=static_cast<float*>(liquid.contents);
            for(unsigned i=0;i<cells;++i) {
                double delta=double(after[i])-before[i];
                condensed+=std::max(delta,0.);
                evaporated+=std::max(-delta,0.);
            }
        } else if(!moist) std::swap(buoyancy,bNext);
        std::swap(cloud,cNext);
        time+=dt;
        return stats;
    }
    void advance(Buffer initial,int frame,float phase) {
        if(!frame) initialize(initial);
        float target=duration*phase;
        double divergence=0;
        while(target-time>1e-5f) { @autoreleasepool {
            float speed=0;
            for(auto face:faces) {
                float peak=0;
                auto f=static_cast<float*>(face.contents);
                for(unsigned i=0;i<face.length/4;++i) peak=std::max(peak,std::abs(f[i]));
                speed+=peak;
            }
            float limit=.5f*dx/(speed+.5f);
            float dt=std::min(target-time,limit);
            if(target-time>limit && target-time<1.1f*limit) dt=(target-time)*.5f;
            auto stats=step(dt);
            divergence=std::max(divergence,stats.peakDivergence);
        }}
        auto u=static_cast<float*>(faces[0].contents),v=static_cast<float*>(faces[1].contents);
        auto w=static_cast<float*>(faces[2].contents),c=static_cast<float*>(cloud.contents);
        if(moist) waterBudget(frame);
        auto ql=moist ? static_cast<float*>(liquid.contents) : nullptr;
        auto sample=static_cast<simd_float4*>(history.contents)+frame*snapshotCells;
        std::fill_n(sample,snapshotCells,simd_float4{});
        float high=0,low=0;
        double mass=0;
        unsigned mixed=0;
        for(unsigned i=0;i<cells;++i) {
            unsigned ix=i+i/n,iy=i+i/(n*n)*n;
            float vz=.5f*(w[i]+w[i+n*n]);
            float change=c[i];
            if(moist) {
                change=ql[i]/liquidScale-c[i];
                // Remove evaporated liquid in proportion to the local passive amount.
                if(change<0) change/=std::max(c[i],1e-6f);
            }
            unsigned stride=n/coarse;
            unsigned dest=i%n/stride+coarse*((i/n)%n/stride+coarse*(i/(n*n)/stride));
            simd_float4 value={.5f*(u[ix]+u[ix+1]),.5f*(v[iy]+v[iy+n]),vz,change};
            sample[dest]+=value/float(stride*stride*stride);
            high=std::max(high,vz);
            low=std::min(low,vz);
            mass+=c[i];
            if(vz>1 && c[i]>.1f && c[i]<.9f) ++mixed;
        }
        if(!std::isfinite(mass)) throw std::runtime_error("invalid tracer");
        log<<frame<<','<<time<<','<<high<<','<<low<<','<<mass<<','<<mixed<<','<<divergence<<std::endl;
    }
};
