#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cmath>
#include <random>
#include <vector>
#include "advection_interpolation.h"

int main() { @autoreleasepool {
    auto gpu=MTLCreateSystemDefaultDevice();
    if (!gpu) return 2;
    auto queue=[gpu newCommandQueue];
    NSError *err=nil;
    auto src=[NSString stringWithContentsOfFile:@"check.metal" encoding:NSUTF8StringEncoding error:&err];
    auto face=[NSString stringWithContentsOfFile:@"face.metal" encoding:NSUTF8StringEncoding error:&err];
    if(!src || !face) return 3;
    src=[src stringByReplacingOccurrencesOfString:@"#include \"face.metal\"" withString:face];
    auto lib=[gpu newLibraryWithSource:src options:nil error:&err];
    if(!lib){ NSLog(@"%@",err); return 4; }
    auto run=[&](NSString *name,std::vector<float> &x,int n) {
        NSError *error=nil;
        auto pipeline=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:name] error:&error];
        if(!pipeline){ NSLog(@"%@",error); exit(5); }
        auto a=[gpu newBufferWithBytes:x.data() length:x.size()*4 options:MTLResourceStorageModeShared];
        auto b=[gpu newBufferWithLength:n*16 options:MTLResourceStorageModeShared];
        auto cmd=[queue commandBuffer];
        auto enc=[cmd computeCommandEncoder];
        [enc setComputePipelineState:pipeline];
        [enc setBuffer:a offset:0 atIndex:0];
        [enc setBuffer:b offset:0 atIndex:1];
        [enc dispatchThreads:MTLSizeMake(n,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
        [enc endEncoding]; [cmd commit]; [cmd waitUntilCompleted];
        if(cmd.status!=MTLCommandBufferStatusCompleted){ NSLog(@"%@",cmd.error); exit(6); }
        auto ptr=(float*)b.contents;
        return std::vector<float>(ptr,ptr+n*4);
    };
    constexpr int n=65536;
    std::mt19937 rng(42);
    std::uniform_real_distribution<float> noise(-1,1);
    std::vector<float> x(9*n);
    for(int i=0;i<n;i++) for(int j=0;j<9;j++) {
        float r=noise(rng);
        switch(i%5){
            case 0:x[9*i+j]=r; break;
            case 1:x[9*i+j]=289+.05f*r; break;
            case 2:x[9*i+j]=j<(i/5)%10?.009f:.0015f; break;
            case 3:x[9*i+j]=sin(.12*(i+j)); break;
            default:x[9*i+j]=.009f+1e-5f*r;
        }
    }
    auto y=run(@"reconstruct",x,n);
    double maxerr=0;
    for(int i=0;i<n;i++){
        auto q=x.data()+9*i;
        // Recenter the reference too, avoiding cancellation in its expanded beta polynomials.
        double d[9];
        for(int j=0;j<9;j++) d[j]=double(q[j])-q[4];
        double ref=q[4]+interp_weno9(d[0],d[1],d[2],d[3],d[4],d[5],d[6],d[7],d[8]);
        double e=fabs(y[i]-ref)/std::max(.01,fabs(ref));
        if(!std::isfinite(e)) return 7;
        maxerr=std::max(maxerr,e);
    }
    printf("WENO9 %d faces, max error / max(0.01, abs(reference)) %.8g\n",n,maxerr);
    if(maxerr>1e-4) return 8;
    for(int dz:{5,2,1}){
        int nz=1500/dz;
        std::vector<float> z(nz);
        for(int k=0;k<nz;k++) z[k]=(k+.5)*dz;
        auto v=run(@"column",z,nz);
        double path=0;
        int base=1500,top=0;
        for(int k=0;k<nz;k++){
            auto q=v.data()+4*k;
            if(!(q[0]>=0 && q[0]<=q[3] && q[1]>0)) return 9;
            if(q[0]>0){ base=std::min(base,k*dz); top=(k+1)*dz; }
            path+=1000.*q[0]*q[1]*dz;
        }
        printf("dz %d m base %d m top %d m LWP %.4f g/m^2\n",dz,base,top,path);
        if(top!=840 || base<500 || base>800 || !(path>10 && path<150)) return 10;
    }
} }
