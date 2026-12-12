#include "Projection.hpp"
#include <algorithm>
#include <cmath>

namespace {
size_t count(GridLevel g) {return size_t(g.size.x)*g.size.y*g.size.z;}
struct Multigrid {
    Compute &gpu;
    std::vector<PressureLevel> levels;
    id<MTLComputePipelineState> op,restrictOp,prolongOp,div,correct;
    id<MTLCommandBuffer> cmd;
    Multigrid(Compute &device,GridLevel grid):gpu(device) {
        op=gpu.pipeline(@"operatorStep"); restrictOp=gpu.pipeline(@"restrictResidual");
        prolongOp=gpu.pipeline(@"prolong"); div=gpu.pipeline(@"divergence"); correct=gpu.pipeline(@"correctFace");
        for (;;) {
            PressureLevel level{grid};
            for(auto slot : {&level.p,&level.temp,&level.rhs,&level.residual}) {
                *slot=[gpu.device newBufferWithLength:4*count(grid) options:MTLResourceStorageModeShared];
                if (!*slot) throw std::runtime_error("pressure allocation failed");
            }
            levels.push_back(level);
            bool changed=false;
            for(int a=0;a<3;++a) if(grid.size[a]>4 && grid.size[a]%2==0) {
                grid.size[a]/=2; grid.inv[a]*=.5f; changed=true;
            }
            if(!changed) break;
        }
    }
    id<MTLComputeCommandEncoder> pass(id<MTLComputePipelineState> pipeline,GridLevel g,
                                       std::initializer_list<id<MTLBuffer>> buffers) {
        auto enc=[cmd computeCommandEncoder]; [enc setComputePipelineState:pipeline];
        [enc setBytes:&g length:sizeof(g) atIndex:0];
        unsigned slot=1;
        for(auto b:buffers) [enc setBuffer:b offset:0 atIndex:slot++];
        return enc;
    }
    void dispatch(id<MTLComputeCommandEncoder> enc,simd_uint4 n) {
        [enc dispatchThreadgroups:MTLSizeMake((n.x+3)/4,(n.y+3)/4,(n.z+3)/4) threadsPerThreadgroup:MTLSizeMake(4,4,4)];
        [enc endEncoding];
    }
    void apply(PressureLevel &l,unsigned smooth) {
        auto enc=pass(op,l.grid,{l.p,l.rhs,smooth?l.temp:l.residual});
        [enc setBytes:&smooth length:4 atIndex:4]; dispatch(enc,l.grid.size);
        if(smooth) std::swap(l.p,l.temp);
    }
    void cycle(size_t k) {
        auto &l=levels[k];
        if(k+1==levels.size()) {
            for(int s=0;s<40;++s) apply(l,1);
            return;
        }
        for(int s=0;s<2;++s) apply(l,1);
        apply(l,0);
        auto &c=levels[k+1];
        auto enc=pass(restrictOp,c.grid,{l.residual,c.rhs,c.p});
        [enc setBytes:&l.grid.size length:16 atIndex:4]; dispatch(enc,c.grid.size);
        cycle(k+1);
        enc=pass(prolongOp,l.grid,{c.p,l.p});
        [enc setBytes:&c.grid.size length:16 atIndex:3]; dispatch(enc,l.grid.size);
        for(int s=0;s<2;++s) apply(l,1);
    }
};
double removeMean(id<MTLBuffer> b,size_t n) {
    auto p=(float*)b.contents; double sum=0;
    for(size_t i=0;i<n;++i) sum+=p[i];
    for(size_t i=0;i<n;++i) p[i]-=float(sum/n);
    return sum/n;
}
}
ProjectionStats project(Compute &gpu,GridLevel grid,std::array<id<MTLBuffer>,3> faces) {
    Multigrid mg(gpu,grid);
    auto &l=mg.levels.front(); size_t n=count(grid);
    mg.cmd=[gpu.queue commandBuffer];
    auto enc=mg.pass(mg.div,grid,{faces[0],faces[1],faces[2],l.rhs});
    mg.dispatch(enc,grid.size); Compute::finish(mg.cmd);
    auto rhs=(float*)l.rhs.contents;
    double norm=0;
    for(size_t i=0;i<n;++i) norm+=double(rhs[i])*rhs[i];
    if(!std::isfinite(norm) || std::abs(removeMean(l.rhs,n))>1e-6*std::sqrt(norm/n)+1e-12)
        throw std::runtime_error("incompatible projection RHS; inspect seam and wall flux");
    memset(l.p.contents,0,4*n);
    auto correctFaces=[&] {
        removeMean(l.p,n);
        mg.cmd=[gpu.queue commandBuffer];
        for(unsigned a=0;a<3;++a) {
            auto faceSize=grid.size; ++faceSize[a];
            enc=mg.pass(mg.correct,grid,{l.p,faces[a]});
            [enc setBytes:&a length:4 atIndex:3]; mg.dispatch(enc,faceSize);
        }
        Compute::finish(mg.cmd);
    };
    ProjectionStats stats{};
    for(unsigned iter=1;norm>0 && iter<=100;++iter) {
        mg.cmd=[gpu.queue commandBuffer]; mg.cycle(0); mg.apply(l,0); Compute::finish(mg.cmd);
        auto r=(float*)l.residual.contents; double r2=0,maxR=0;
        for(size_t i=0;i<n;++i) {r2+=double(r[i])*r[i]; maxR=std::max(maxR,std::abs(double(r[i])));}
        stats={iter,std::sqrt(r2/norm),maxR/grid.inv.w};
        if(stats.relativeResidual<=1e-5 && stats.peakDivergence<=1e-5) break;
        if(iter%8==0 && grid.size.x>=256){
            // Defect correction avoids the FP32 pressure floor on fine meshes.
            correctFaces();
            mg.cmd=[gpu.queue commandBuffer];
            enc=mg.pass(mg.div,grid,{faces[0],faces[1],faces[2],l.rhs});
            mg.dispatch(enc,grid.size);Compute::finish(mg.cmd);
            removeMean(l.rhs,n);memset(l.p.contents,0,4*n);
        }
        if(iter==100) throw std::runtime_error("multigrid convergence limit");
    }
    correctFaces(); return stats;
}
