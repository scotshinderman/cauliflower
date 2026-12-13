// Projection on the same periodic XY / closed Z MAC grid. Pressure here
// is the velocity potential scaled by dt/dx. Cell spacing is isotropic.
// One 128-thread group transforms a 256-sample real or complex line.
#include <metal_stdlib>
using namespace metal;
inline void fft(threadgroup float2 *v, uint lane, float sign) {
    for(uint halfWidth=1;halfWidth<256;halfWidth*=2){
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint j=lane&(halfWidth-1);
        uint i=2*lane-j;
        float c;
        float s=sincos(sign*M_PI_F*float(j)/float(halfWidth),c);
        float2 a=v[i],b=v[i+halfWidth];
        float2 w=b*c+float2(-b.y,b.x)*s;
        v[i]=a+w;
        v[i+halfWidth]=a-w;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
}
inline float diff(device const float *u, device const float *v,device const float *w,uint i) {
    uint a=i+(i>>8),b=i+((i>>16)<<8);
    return (u[a+1]-u[a])+(v[b+256]-v[b])+(w[i+65536]-w[i]);
}
kernel void transformX(device const float *u,device const float *v,device const float *w,
                       device float2 *spec,uint lane [[thread_index_in_threadgroup]],
                       uint3 g [[threadgroup_position_in_grid]]) {
    threadgroup float2 line[256];
    for(uint j=lane;j<256;j+=128)
        line[reverse_bits(j)>>24]=float2(diff(u,v,w,256*g.x+j),0);
    fft(line,lane,-1.f);
    for(uint j=lane;j<=128;j+=128) spec[g.x*129+j]=line[j];
}
kernel void transformY(device float2 *spec,constant int &direction,uint lane [[thread_index_in_threadgroup]],
                       uint3 g [[threadgroup_position_in_grid]]) {
    threadgroup float2 line[256];
    uint base=(g.x/129)*33024+g.x%129;
    for(uint j=lane;j<256;j+=128) line[reverse_bits(j)>>24]=spec[base+j*129];
    fft(line,lane,float(direction));
    for(uint j=lane;j<256;j+=128) spec[base+j*129]=line[j];
}
// Solve the vertical Neumann tridiagonal for each Fourier pair. The
// horizontal eigenvalue uses the discrete stencil, not continuum k^2.
kernel void column(device float2 *spec,device float *coeff,constant uint &nz,uint i [[thread_position_in_grid]]){
    constexpr uint step=33024;
    if(i==0){
        float2 avg=0;
        for(uint k=0;k<nz;k++)avg+=spec[k*step];
        avg/=float(nz);
        float2 gradient=0,value=0;
        for(uint k=0;k<nz;k++){
            gradient+=spec[k*step]-avg;
            spec[k*step]=value;
            value+=gradient;
        }
        return;
    }
    float2 q=sin(float2(i%129,i/129)*(M_PI_F/256.f));
    float lambda=4.f*dot(q,q);
    float inv=0;
    float2 d=0;
    for(uint k=0;k<nz;k++){
        uint j=i+k*step;
        inv=1.f/((k==0||k+1==nz?1.f:2.f)+lambda-inv);
        d=(d-spec[j])*inv;
        coeff[j]=inv;spec[j]=d;
    }
    for(int k=int(nz)-2;k>=0;k--){
        uint j=i+uint(k)*step;
        d=spec[j]+coeff[j]*d;
        spec[j]=d;
    }
}
kernel void backX(device const float2 *spec,device float *p,uint lane [[thread_index_in_threadgroup]],
                  uint3 g [[threadgroup_position_in_grid]]) {
    threadgroup float2 line[256];
    for(uint j=lane;j<256;j+=128){
        float2 a=spec[g.x*129+min(j,256-j)];
        if(j>128)a.y=-a.y;
        line[reverse_bits(j)>>24]=a;
    }
    fft(line,lane,1.f);
    for(uint j=lane;j<256;j+=128)p[256*g.x+j]=line[j].x/65536.f;
}
kernel void subtractGradient(device float *u,device float *v,device float *w,device const float *p,
                             uint i [[thread_position_in_grid]]) {
    uint a=i+(i>>8),b=i+((i>>16)<<8);
    u[a]-=p[i]-p[(i&~255u)|((i-1)&255u)];
    v[b]-=p[i]-p[(i&~65535u)|((i-256)&65535u)];
    if(i>=65536) w[i]-=p[i]-p[i-65536];
    if(!(i&255u))u[a+256]=u[a];
    if(!(i&65280u))v[b+65536]=v[b];
}
// Report maximum component speeds, actual divergence.
kernel void checkFlow(device const float *u,device const float *v,device const float *w,device float4 *result,
                      uint i [[thread_position_in_grid]],uint lane [[thread_index_in_simdgroup]]) {
    float4 m=abs(float4(u[i+(i>>8)],v[i+((i>>16)<<8)],w[i],.5f*diff(u,v,w,i)));
    m=simd_max(m);
    if(!lane)result[i/32]=m;
}
