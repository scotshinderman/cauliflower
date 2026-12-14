#include <metal_stdlib>
using namespace metal;
struct Camera {
    float4 sun,forward,right,up,center;
    float4 box; // lower and upper z, extinction majorant, horizontal view size
    uint4 image; // width, height, first sample, path count
    uint4 opts;
    float4 phase;  // reduced scattering asymmetry in x
};
constexpr sampler linear3(coord::normalized,address::repeat,filter::linear);
inline float3 uv(float3 p){return p/float3(3360,3360,1500);}
inline float sigma(texture3d<float> extinction,float3 p){
    if(p.z<=0 || p.z>=1500)return 0;
    return extinction.sample(linear3,uv(p)).x;
}
// Optical depth for next-event estimation. Integrate periodically in x,y.
kernel void light(texture3d<float> extinction,texture3d<float,access::write> trans,
                  constant Camera &c,uint3 i [[thread_position_in_grid]]){
    float3 p=(float3(i)+.5f)*float3(3360.f/extinction.get_width(),3360.f/extinction.get_height(),5);
    float tau=0;
    if(p.z>=c.box.x-6 && p.z<c.box.y){
        float last=(c.box.y-p.z)/c.sun.z;
        for(float t=0;t<last && tau<20;t+=4){
            float step=min(4.f,last-t);
            float3 q=p+(t+.5f*step)*c.sun.xyz;
            if(c.opts.y&&(any(q.xy<0)||any(q.xy>=3360)))break;
            tau+=sigma(extinction,q)*step;
        }
    }
    trans.write(float4(exp(-tau)),i);
}
inline float rand01(thread uint &state){
    state=state*747796405u+2891336453u;
    uint x=((state>>((state>>28u)+4u))^state)*277803737u;
    return (float(((x>>22u)^x)>>9u)+.5f)/8388608.f;
}
// The host supplies the delta-Eddington reduced asymmetry.
inline float hg(float mu,float g){
    float k=1+g*g-2*g*mu;
    return (1-g*g)/(4*M_PI_F*k*sqrt(k));
}
inline float3 turn(float3 d,thread uint &s,float g){
    float r=(1-g*g)/(1-g+2*g*rand01(s));
    float mu=abs(g)<1e-5f?2*rand01(s)-1:clamp((1+g*g-r*r)/(2*g),-1.f,1.f);
    float3 x=normalize(cross(d,abs(d.z)<.98f?float3(0,0,1):float3(1,0,0)));
    float cosphi,sinphi=sincos(2*M_PI_F*rand01(s),cosphi);
    return mu*d+sqrt(max(0.f,1-mu*mu))*(cosphi*x+sinphi*cross(d,x));
}
// Backward random walk. Skip null collisions and sample the sun at every
// real collision. Escape rays terminate on skylight or a dark ocean boundary.
kernel void paths(texture3d<float> extinction,texture3d<float> trans,
                  device float4 *pixels,constant Camera &c,uint2 i [[thread_position_in_grid]]){
    uint idx=i.x+c.image.x*i.y;
    float3 sum=0;
    for(uint a=0;a<c.image.w;a++){
        uint rng=idx*9781u+(c.image.z+a)*6271u+1u;
        float2 q=(float2(i)+float2(rand01(rng),rand01(rng))-.5f*float2(c.image.xy))*c.box.w/c.image.x;
        float3 d=c.forward.xyz,p=c.center.xyz+c.right.xyz*q.x-c.up.xyz*q.y;
        // Intersect the orthographic line with the finite hybrid domain.
        // Include the clear air above and below the cloud for level views.
        if(c.opts.y){
            float3 safe=select(d,float3(1e-7f),abs(d)<1e-7f);
            float3 t0=-p/safe,t1=(float3(3360,3360,1500)-p)/safe;
            float3 entry=min(t0,t1),leave=max(t0,t1);
            float nearT=max(entry.x,max(entry.y,entry.z));
            if(nearT>=min(leave.x,min(leave.y,leave.z))){
                sum+=float3(.103,.23,.46);continue;
            }
            p+=d*nearT;
        }else p+=d*((c.box.y-p.z)/d.z);
        float weight=1;
        uint b=0;
        for(uint trial=0;trial<2048;trial++){
            p-=d*(log(rand01(rng))/c.box.z);
            bool outsideXY=any(p.xy<0)||any(p.xy>=3360);
            if(c.opts.y && (outsideXY || p.z<0 || p.z>=1500)){
                float3 clear=outsideXY?float3(.103,.23,.46):
                    (p.z>=1500?float3(.085,.165,.31):float3(.035,.052,.067));
                sum+=weight*clear;
                break;
            }
            if(!c.opts.y && (p.z>c.box.y || p.z<c.box.x)){
                float3 outside=p.z>c.box.y?float3(.045,.09,.165):float3(.008,.022,.047);
                sum+=weight*outside;
                break;
            }
            if(rand01(rng)*c.box.z>=sigma(extinction,p))continue;
            float beam=trans.sample(linear3,uv(p)).x;
            sum+=weight*float3(5.2,4.92,4.35)*beam*hg(dot(d,c.sun.xyz),c.phase.x);
            if(++b>=c.opts.x)break;
            if(b>=10){
                float survive=c.opts.y?.985f:.93f;
                if(rand01(rng)>survive)break;
                weight/=survive;
            }
            d=turn(d,rng,c.phase.x);
        }
    }
    pixels[idx]=float4(sum,0)+(c.image.z?pixels[idx]:float4(0));
}
