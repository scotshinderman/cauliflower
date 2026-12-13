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
// Reduced scattering approximation for cloud droplets. Each iteration propagates
// radiance across the volume in fourteen directions, including through clear gaps.
kernel void beam(texture3d<float> density,device float2 *optics,device float *source,
                 constant Settings &s,uint3 id [[thread_position_in_grid]]) {
    uint3 n=uint3(density.get_width(),density.get_height(),density.get_depth());
    uint i=id.x+n.x*(id.y+n.y*id.z);
    float sigma=4*density.read(id).r;
    float3 p=(float3(id)+.5f)*s.span.xyz/float3(n);
    float tau=sigma>0 ? sunDepth(density,p,s.span.xyz,normalize(float3(-.55,-.45,.71)),s.steps.y) : 0;
    float direct=sigma>0 ? exp(-.3f*tau)/(4*M_PI_F) : 0;
    optics[i]=float2(exp(-.15f*sigma*s.steps.y),direct);
    source[i]=direct;
}

kernel void sweep(device const float2 *optics,device const float *source,device float *mean,
                  constant uint4 &params,uint2 line [[thread_position_in_grid]]) {
    uint direction=params.w;
    int3 n=int3(params.xyz),cell=0,step=0;
    if(direction<6) {
        uint axis=direction%3;
        cell[(axis+1)%3]=line.x;
        cell[(axis+2)%3]=line.y;
        step[axis]=direction<3 ? 1 : -1;
        cell[axis]=direction<3 ? 0 : n[axis]-1;
    } else {
        // Start on each incoming face, assigning shared edges to the first face.
        uint face=line.y/n.x;
        uint row=line.y%n.x;
        if((face>=1 && line.x==0) || (face==2 && row==0)) return;
        cell=face==0 ? int3(0,line.x,row) : (face==1 ? int3(line.x,0,row) : int3(line.x,row,0));
        for(int axis=0;axis<3;++axis) {
            step[axis]=((direction-6)&(1u<<axis)) ? 1 : -1;
            if(step[axis]<0) cell[axis]=n[axis]-1-cell[axis];
        }
    }
    float intensity=0;
    while(all(cell>=0) && all(cell<n)) {
        uint i=cell.x+n.x*(cell.y+n.y*cell.z);
        float transmission=optics[i].x;
        if(direction>=6) transmission=pow(transmission,1.7320508f);
        float local=source[i];
        float center=mix(local,intensity,transmission);
        mean[i]=(params.w==0 ? 0.f : mean[i])+center/14.f;
        intensity=mix(local,center,transmission);
        cell+=step;
    }
}

kernel void scatter(device const float2 *optics,device float *source,device const float *mean,
                    texture3d<float,access::write> field,uint3 id [[thread_position_in_grid]]) {
    uint i=id.x+field.get_width()*(id.y+field.get_height()*id.z);
    source[i]=optics[i].y+.98f*mean[i];
    field.write(float4(mean[i]),id);
}

float4 march(texture3d<float> density,texture3d<float> diffuse,float3 o,float3 d,float3 sun,constant Settings &s) {
    float3 span=s.span.xyz;
    float2 hit=interval(o,d,span);
    float T=1; float3 L=0;
    float3 sky=float3(.020,.035,.085);
    float3 diffuseFill=(s.steps.z>=13&&s.steps.z<=15)?float3(.024,.033,.054):float3(.068,.082,.115);
    for(float t=hit.x;t<hit.y && T>.0001f;t+=s.steps.x) {
        float ds=min(s.steps.x,hit.y-t);
        float3 p=o+(t+.5f*ds)*d;
        float sigma=4*density.sample(linearVolume,p/span).r;
        if(sigma<=0) continue;
        float tau=sunDepth(density,p,span,sun,s.steps.y);
        float direct=0,weight=1,g=.877f,extinctionScale=1;
        for(int k=0;k<(s.corner.w>0 ? 1 : 4);++k) {
            direct+=weight*phase(dot(d,sun),g)*exp(-extinctionScale*tau);
            weight*=.8f; extinctionScale*=.28f; g*=.42f;
        }
        if(s.corner.w>0) {
            direct+=1.23f*diffuse.sample(linearVolume,p/span).r;
        }
        float tauSeg=sigma*ds;
        float alpha=tauSeg<.001f ? tauSeg*(1-.5f*tauSeg) : 1-exp(-tauSeg);
        L+=T*alpha*(float3(2.6,2.5,2.3)*direct+diffuseFill);
        T*=exp(-sigma*ds);
    }
    return float4(L+T*sky,1-T);
}
void camera(texture3d<float> density,texture3d<float> diffuse,device float4 *pixels,
            constant Settings &s,constant uint2 &size,uint2 id) {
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
        if(s.steps.z==9 || s.steps.z==10) {
            target=float3(1380,890,1350);
            eye=target+.77f*(s.steps.z==9 ? float3(1400,-2150,0) : float3(2150,1400,0));
        }
        f=normalize(target-eye); cameraUp=float3(0,0,1);
        sun=normalize(float3(-.55,-.45,.71));
    }
    if(s.steps.z==11 || s.steps.z==12) {
        // Houdini study: USD camera and sun, Y up.
        eye=float3(25.1828894,-9.74721377,50.22435003);
        f=normalize(float3(-.366309323,.279893859,-.887398956));
        if(s.steps.z==12) eye+=float3(0,3.15f,0)-9.f*f;
        cameraUp=float3(0,1,0);
        sun=normalize(float3(.273548,.916363,-.292320));
    }
    float3 right=normalize(cross(f,cameraUp)), up=cross(right,f);
    float2 uv=((float2(id)+.5f)/float2(size)*2-1)*((s.steps.z==11||s.steps.z==12)?.414214f:tan(54.43f*M_PI_F/360));
    float3 d=normalize(f+right*uv.x-up*uv.y*float(size.y)/size.x);
    float3 o=eye-s.corner.xyz;
    if(s.steps.z==13) {
        // Orthographic, Y up. A low side light exposes the lobe valleys.
        o=.5f*s.span.xyz+float3(uv.x, -uv.y*float(size.y)/size.x, 0)*s.span.y*.5f*float(size.x)/size.y/tan(54.43f*M_PI_F/360);
        o.z=s.span.z+1.f;
        d=float3(0,0,-1);
        sun=normalize(float3(-.85,.78,-.26));
    }
    if(s.steps.z==14 || s.steps.z==15) {
        // Fixed front and side projections of the entire Z-up volume.
        // Both views preserve the same light in world space.
        float3 span=s.span.xyz;
        float2 xy=(float2(id)+.5f)/float2(size);
        bool side=s.steps.z==15;
        o=side?float3(span.x+1,xy.x*span.y,(1-xy.y)*span.z)
              :float3(xy.x*span.x,-1,(1-xy.y)*span.z);
        d=side?float3(-1,0,0):float3(0,1,0);
        sun=normalize(float3(-.85,.26,.78));
    }
    if(s.steps.z==7){
        o=float3((id.x+.5f)/size.x*s.span.x,-1,600+(size.y-id.y-.5f)/size.y*2697.6f);
        d=float3(0,1,0);
    }
    pixels[id.x+size.x*id.y]=march(density,diffuse,o,d,sun,s);
}

kernel void probe(texture3d<float> density [[texture(0)]],device float4 *result [[buffer(0)]],
                  constant Settings &s [[buffer(1)]],constant float4 *rays [[buffer(2)]],
                  uint id [[thread_position_in_grid]]) {
    float3 o=rays[2*id].xyz,d=rays[2*id+1].xyz;
    float4 pixel=march(density,density,o,d,float3(0,0,1),s);
    result[2*id]=pixel;
    float2 hit=interval(o,d,s.span.xyz);
    result[2*id+1]=float4(hit.y>hit.x ? sunDepth(density,o+hit.x*d,s.span.xyz,d,s.steps.y) : 0);
}

kernel void render(texture3d<float> density [[texture(0)]],device float4 *pixels [[buffer(0)]],
                   constant Settings &s [[buffer(1)]],constant uint2 &size [[buffer(2)]],
                   uint2 id [[thread_position_in_grid]]) {
    camera(density,density,pixels,s,size,id);
}

kernel void renderDiffuse(texture3d<float> density [[texture(0)]],texture3d<float> diffuse [[texture(1)]],
                          device float4 *pixels [[buffer(0)]],constant Settings &s [[buffer(1)]],
                          constant uint2 &size [[buffer(2)]],uint2 id [[thread_position_in_grid]]) {
    camera(density,diffuse,pixels,s,size,id);
}
