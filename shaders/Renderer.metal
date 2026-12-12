#include <metal_stdlib>
using namespace metal;
constexpr sampler linearVolume(coord::normalized,address::clamp_to_edge,filter::linear);
struct Settings { float4 corner, span, steps; };
float2 interval(float3 o,float3 d,float3 span) {
    float2 t=float2(0,INFINITY);
    for(uint a=0;a<3;++a) {
        if(abs(d[a])<1e-8f) {
            if(o[a]<0 || o[a]>span[a]) return float2(1,0);
        } else {
            float p=-o[a]/d[a], q=(span[a]-o[a])/d[a];
            t=float2(max(t.x,min(p,q)),min(t.y,max(p,q)));
        }
    }
    return t;
}
float phase(float mu,float g) {
    return (1-g*g)/(4*M_PI_F*pow(1+g*g-2*g*mu,1.5f));
}
float sunDepth(texture3d<float> density,float3 p,float3 span,float3 sun,float step) {
    float end=interval(p,sun,span).y,tau=0;
    for(float l=0;l<end && tau<64;l+=step) {
        float dl=min(step,end-l);
        tau+=4*dl*density.sample(linearVolume,(p+(l+.5f*dl)*sun)/span).r;
    }
    return tau;
}
float4 march(texture3d<float> density,float3 o,float3 d,float3 sun,constant Settings &s) {
    float3 span=s.span.xyz;
    float2 hit=interval(o,d,span);
    float T=1; float3 L=0;
    float3 sky=float3(.020,.035,.085);
    float3 diffuseFill=float3(.068,.082,.115);
    for(float t=hit.x;t<hit.y && T>.0001f;t+=s.steps.x) {
        float ds=min(s.steps.x,hit.y-t);
        float3 p=o+(t+.5f*ds)*d;
        float sigma=4*density.sample(linearVolume,p/span).r;
        if(sigma<=0) continue;
        float tau=sunDepth(density,p,span,sun,s.steps.y);
        float direct=0,weight=1,g=.877f,extinctionScale=1;
        for(int k=0;k<4;++k) {
            direct+=weight*phase(dot(d,sun),g)*exp(-extinctionScale*tau);
            weight*=.8f; extinctionScale*=.28f; g*=.42f;
        }
        float tauSeg=sigma*ds;
        float alpha=tauSeg<.001f ? tauSeg*(1-.5f*tauSeg) : 1-exp(-tauSeg);
        L+=T*alpha*(float3(2.6,2.5,2.3)*direct+diffuseFill);
        T*=exp(-sigma*ds);
    }
    return float4(L+T*sky,1-T);
}
kernel void render(texture3d<float> density [[texture(0)]],device float4 *pixels [[buffer(0)]],
                   constant Settings &s [[buffer(1)]],constant uint2 &size [[buffer(2)]],
                   uint2 id [[thread_position_in_grid]]) {
    if(any(id>=size)) return;
    float3 eye=float3(648.064,-82.473,-63.856);
    float3 f=normalize(float3(6.021,100.043,-43.679)-eye);
    float3 cameraUp=float3(.273,.962,-.009);
    float3 sun=normalize(float3(.5826,.766,.2717));
    if(s.steps.z>0) {
        float3 target=float3(1000,1000,840);
        bool wide=s.steps.z>=3;
        if(wide) target.z=1180;
        bool front=s.steps.z==1 || s.steps.z==3;
        eye=target+(wide?2.25f:1.f)*(front ? float3(1400,-2150,40) : float3(2150,1400,40));
        if(s.steps.z>=5) {
            target.z=s.steps.w;
            eye=target+.82f*(s.steps.z==5 ? float3(1400,-2150,40) : float3(2150,1400,40));
        }
        if(s.steps.z==8) {
            target=float3(1024,800,s.steps.w);
            eye=target+1.32f*float3(1400,-2150,40);
        }
        f=normalize(target-eye); cameraUp=float3(0,0,1);
        sun=normalize(float3(-.55,-.45,.71));
    }
    float3 right=normalize(cross(f,cameraUp)), up=cross(right,f);
    float2 uv=((float2(id)+.5f)/float2(size)*2-1)*tan(54.43f*M_PI_F/360);
    float3 d=normalize(f+right*uv.x-up*uv.y*float(size.y)/size.x);
    float3 o=eye-s.corner.xyz;
    if(s.steps.z==7){
        o=float3((id.x+.5f)/size.x*s.span.x,-1,600+(size.y-id.y-.5f)/size.y*2697.6f);
        d=float3(0,1,0);
    }
    pixels[id.x+size.x*id.y]=march(density,o,d,sun,s);
}

kernel void probe(texture3d<float> density [[texture(0)]],device float4 *result [[buffer(0)]],
                  constant Settings &s [[buffer(1)]],constant float4 *rays [[buffer(2)]],
                  uint id [[thread_position_in_grid]]) {
    float3 o=rays[2*id].xyz,d=rays[2*id+1].xyz;
    float4 pixel=march(density,o,d,float3(0,0,1),s);
    result[2*id]=pixel;
    float2 hit=interval(o,d,s.span.xyz);
    result[2*id+1]=float4(hit.y>hit.x ? sunDepth(density,o+hit.x*d,s.span.xyz,d,s.steps.y) : 0);
}
