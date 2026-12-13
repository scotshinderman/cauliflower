#include <metal_stdlib>
using namespace metal;

struct Layout { uint4 dims; float4 origin; };
uint voxelIndex(uint3 q, constant Layout &g) {
    return q.x+g.dims.x*(q.y+q.z*g.dims.y);
}
float3 world(uint3 q, constant Layout &g) {
    return g.origin.xyz+g.origin.w*float3(q);
}
// Distance to the union of spheres. Positive inside, in Houdini scene units.
kernel void spheres(constant Layout &g,device const float4 *points,device float *field,
                    uint3 q [[thread_position_in_grid]]) {
    float3 p=world(q,g);
    float d=-5.f;
    for(uint j=0;j<g.dims.w;++j) {
        float4 a=points[j];
        d=max(d,a.w-length(p-a.xyz));
    }
    field[voxelIndex(q,g)]=d;
}

#ifdef MODEL_SIMPLEX
// Four compact gradient contributions from the containing tetrahedron.
// Radius squared 1/2 makes the contribution vanish at a shared face.
float simplexCorner(int3 p,float3 r,uint seed) {
    uint h=as_type<uint>(p.x)*1597334677u ^ as_type<uint>(p.y)*3812015801u ^
           as_type<uint>(p.z)*2798796415u ^ seed;
    h=(h^(h>>16))*2246822519u;
    h=(h^(h>>13))*3266489917u;
    h^=h>>16;
    float3 grad=float3((h&1)?1:-1,(h&2)?1:-1,(h&4)?1:-1);
    grad[(h>>3)%3]=0;
    float a=max(0.f,.5f-dot(r,r));
    a*=a;
    return a*a*dot(grad,r);
}
float noise3(float3 p,uint seed) {
    // Approximate the original value field's spatial bandwidth and variance.
    p*=.49f;
    int3 base=int3(floor(p+dot(p,float3(1.f/3))));
    float3 r=p-float3(base)+dot(float3(base),float3(1.f/6));
    int xy=r.x>=r.y,xz=r.x>=r.z,yz=r.y>=r.z;
    int3 rank=int3(xy+xz,1-xy+yz,2-xz-yz);
    int3 a=min(rank,1),b=max(rank-1,0);
    return 74.f*(simplexCorner(base,r,seed)
        +simplexCorner(base+b,r-float3(b)+1.f/6,seed)
        +simplexCorner(base+a,r-float3(a)+1.f/3,seed)
        +simplexCorner(base+1,r-.5f,seed));
}
#else
float randomCorner(int3 p,uint seed) {
    uint h=as_type<uint>(p.x)*1597334677u ^ as_type<uint>(p.y)*3812015801u ^
           as_type<uint>(p.z)*2798796415u ^ seed;
    h=(h^(h>>16))*2246822519u;
    h=(h^(h>>13))*3266489917u;
    return float(h^(h>>16))*(2.f/4294967296.f)-1.f;
}
float noise3(float3 p,uint seed) {
    int3 b=int3(floor(p));
    float3 f=fract(p);
    f=f*f*(3.f-2.f*f);
    float c[4];
    for(int k=0;k<4;++k) {
        int3 l=b+int3(0,k&1,k>>1);
        c[k]=mix(randomCorner(l,seed),randomCorner(l+int3(1,0,0),seed),f.x);
    }
    return mix(mix(c[0],c[1],f.y),mix(c[2],c[3],f.y),f.z);
}
#endif
float3 warp(float3 p) {
    return float3(noise3(p,23),noise3(p,73),noise3(p,97));
}
float fieldAt(device const float *field,constant Layout &g,float3 p) {
    float3 q=clamp((p-g.origin.xyz)/g.origin.w,0.f,float3(g.dims.xyz)-1.001f);
    uint i=voxelIndex(uint3(q),g),dy=g.dims.x,dz=dy*g.dims.y;
    float3 f=fract(q);
    float4 a=float4(field[i],field[i+dy],field[i+dz],field[i+dy+dz]);
    ++i;
    float4 b=float4(field[i],field[i+dy],field[i+dz],field[i+dy+dz]);
    float4 c=mix(a,b,f.x);
    return mix(mix(c.x,c.y,f.y),mix(c.z,c.w,f.y),f.z);
}
float surfaceDepth(float3 p,float d) {
    if(d > -1.65f && d<2.25f) {
        float3 x=p/1.8f;
        float3 u=x+.62f*warp(.79f*x)+.22f*warp(1.6f*x);
        float amp=.42f;
        float offset=.66f;
        for(int k=0;k<4;++k) {
            float n=noise3(u,141+uint(k)*103);
            offset+=amp*(.08f+.46f*n-.88f*(n*n-.14f));
            u=float3(u.y+.33f*u.x,u.z-.33f*u.y,u.x-.33f*u.z)*2.01234f+.39f*warp(u);
            amp*=.68f;
        }
        float3 grit=warp(p*2.48f);
        offset+=.17f*noise3(p*2.7f+.68f*grit,72)+.09f*noise3(p*5.2f,15);
        d+=offset;
    }
    return d;
}
kernel void billows(constant Layout &g,device const float *field,device float *shape,
                    uint3 q [[thread_position_in_grid]]) {
    uint i=voxelIndex(q,g);
    float3 p=world(q,g);
    float d=min(field[i],p.y-.05f);
    shape[i]=surfaceDepth(p,d);
}

kernel void combine(constant Layout &g,device const float *shape,device float *density,
                    constant uint &wisps,uint3 q [[thread_position_in_grid]]) {
    uint i=voxelIndex(q,g);
    float3 p=world(q,g);
    float d=shape[i];
    float core=wisps==2?density[i]:smoothstep(-.22f,.52f,d)*mix(1.f,.5f,smoothstep(.15f,1.6f,d));
    if(wisps && p.y<3.6f) {
        // Advect the bottom slice backwards through anisotropic noise before compositing.
        float3 a=p+.22f*warp(p*3.f)+.13f*warp(p*5.5f);
        // Drift most of the torn base outward and downwind.
        float wind=smoothstep(-14.f,15.f,p.x);
        a-=float3(2.23f*wind,-.71f,1.52f*wind);
        for(int k=0;k<6;++k) {
            float3 v=warp(a*.52f)+.48f*warp(a*1.12f)+.21f*warp(a*2.28f);
            a-=float3(.61f,.26f,.67f)*v;
        }
        float clip=.38f+1.25f*noise3(a*.2f+6.f,73);
        float w=smoothstep(-.14f,.22f,fieldAt(shape,g,a))*(1-smoothstep(clip-.25f,clip+.25f,a.y));
        w*=max(0.f,.58f+.8f*noise3(a*.5f,241)+.4f*noise3(a,31));
        w*=smoothstep(-.8f,.78f,noise3(p*4.85f,44))*(.14f+.44f*wind);
        core=max(core,w*(1-smoothstep(2.f,3.6f,p.y)));
    }
    density[i]=core;
}

struct Transform { float4 rest,current,rotation; };
// Fit an inverse deformation from smooth overlapping local sphere transforms.
// Store displacement to keep half precision accurate when positions are large.
kernel void restField(constant Layout &g,device const Transform *poses,
                      texture3d<half,access::write> rest [[texture(0)]],
                      uint3 q [[thread_position_in_grid]]) {
    float3 p=g.origin.xyz+g.origin.w*(float3(q)*4.f+1.5f);
    float3 delta=0;
    float total=0;
    for(uint j=0;j<g.dims.w;++j) {
        Transform a=poses[j];
        float3 r=p-a.current.xyz;
        float depth=a.current.w-length(r);
        if(depth < -4.f) continue;
        float w=exp2(2.65f*depth)*a.rotation.z;
        float3 right=float3(.92434f,0,-.38156f),up=float3(0,1,0);
        float x=dot(r,right),c=a.rotation.x-1,s=a.rotation.y;
        r+=right*(x*c+r.y*s)+up*(r.y*c-x*s);
        float3 ref=a.rest.xyz+r*max(.88f,a.rest.w/a.current.w);
        delta+=(ref-p)*w;
        total+=w;
    }
    rest.write(half4(half3(delta/max(total,1e-7f)),1),q);
}
// Evaluate detail in the coordinates of each overlapping tower guide and bud.
// Blend scalar displacements rather than averaging unrelated texture positions.
// Normalizing by the L2 norm keeps their variance from collapsing at seams.
float lobeDetail(float3 p,device const Transform *poses,uint count,uint firstBud) {
    float displacement=0,energy=0;
    float3 right=float3(.92434f,0,-.38156f),up=float3(0,1,0);
    for(uint k=0;k<5+count-firstBud;++k) {
        uint j=k<5?33+k:firstBud+k-5;
        Transform a=poses[j];
        float3 r=p-a.current.xyz;
        float d=a.current.w-length(r);
        if(d<=-2.8f || a.rotation.z==0) continue;
        float w=exp2(2.5f*d)*a.rotation.z*smoothstep(-2.8f,-1.55f,d);
        float x=dot(r,right),c=a.rotation.x-1,s=a.rotation.y;
        r+=right*(x*c+r.y*s)+up*(r.y*c-x*s);
        float3 local=r*max(.92f,a.rest.w/a.current.w)+a.rest.xyz;
        uint seed=1589u*j+73u;
        float3 u=local*.94f;
        float3 q=u+.29f*warp(u*.77f);
        float n=noise3(q,seed);
        float fine=noise3(q*2.17f+.25f*warp(q),seed+121);
        float detail=.64f*(.31f-abs(n))+.23f*fine+.115f*noise3(local*4.2f,seed+211);
        displacement+=w*detail;
        energy+=w*w;
    }
    return displacement*rsqrt(energy+.0005f);
}
kernel void movingBillows(constant Layout &g,device const float *field,device float *shape,
                           constant uint &moving,device const Transform *poses,constant float4 &controls,texture3d<half> rest [[texture(0)]],
                           uint3 q [[thread_position_in_grid]]) {
    constexpr sampler linearGrid(coord::normalized,filter::linear,address::clamp_to_edge);
    uint i=voxelIndex(q,g);
    float3 p=world(q,g);
    float depth=min(field[i],p.y-.05f);
    if(moving && depth > -1.65f && depth<2.25f) {
        float3 uv=(float3(q)+.5f)/float3(g.dims.xyz);
        float3 displacement=float3(rest.sample(linearGrid,uv).xyz)*smoothstep(2.f,4.f,p.y);
        p+=displacement;
    }
    float result=surfaceDepth(p,depth);
    if(controls.z>0 && depth> -1.65f && depth<2.25f) {
        float w=controls.z*smoothstep(2.5f,5.f,world(q,g).y);
        result=mix(result,depth+.64f,.24f*w);
    }
    if(controls.x>0 && depth > -1.65f && depth < 1.f) {
        float3 pos=world(q,g);
        float strength=smoothstep(3.5f,8.5f,pos.y)*controls.x;
        strength*=smoothstep(-1.65f,-1.17f,depth)*(1.f-smoothstep(.36f,1.f,depth));
        if(strength>0) result+=strength*(1-.42f*controls.z)*lobeDetail(pos,poses,g.dims.w,uint(controls.y));
    }
    shape[i]=result;
}

// The first profile is evaluated in undeformed coordinates. The surface
// moves by (billowed depth - original depth) along the local normal.
kernel void rimProfile(constant Layout &g,device const float *field,device float *rim,
                       uint3 q [[thread_position_in_grid]]) {
    uint i=voxelIndex(q,g);
    float d=min(field[i],world(q,g).y-.05f);
    rim[i]=smoothstep(-.07f,.07f,d)*mix(1.f,.5f,saturate((d-.25f)/.25f));
}
kernel void pullRim(constant Layout &g,device const float *field,device const float *rim,
                    device const float *shape,device float *warped,uint3 q [[thread_position_in_grid]]) {
    uint i=voxelIndex(q,g);
    float3 p=world(q,g);
    float depth=min(field[i],p.y-.05f);
    float shift=shape[i]-depth;
    if(shape[i]<-.16f || depth>2.3f || shift==0.f || any(q==0) || any(q==g.dims.xyz-1)) {
        warped[i]=shape[i]<-.16f?0.f:rim[i];
        return;
    }
    uint y=g.dims.x,z=y*g.dims.y;
    // Outside the narrow band all boundary voxels have already returned.
    float3 grad=float3(field[i+1]-field[i-1],field[i+y]-field[i-y],field[i+z]-field[i-z]);
    if(p.y-.05f<field[i]) grad=float3(0,1,0);
    float3 normal=grad/max(length(grad),.0001f);
    float moved=fieldAt(rim,g,p+shift*normal);
    // At a sphere intersection the backtrace can hit the opposite wall.
    // Use the profile in normal distance there to keep the interior filled.
    float fallback=smoothstep(-.07f,.07f,shape[i])*mix(1.f,.5f,saturate((shape[i]-.25f)/.25f));
    warped[i]=mix(fallback,moved,smoothstep(.03f,.3f,shape[i])*smoothstep(.3f,.5f,moved));
}

// Rebuild the distance to the disturbed rim at half resolution. Use a
// first-order upwind Eikonal update in grid units, truncated at 1.6 units.
kernel void rimDistance(constant Layout &g,device const float *warped,device half *dist,
                         uint3 q [[thread_position_in_grid]]) {
    uint3 n=g.dims.xyz/2;
    float value=fieldAt(warped,g,g.origin.xyz+(2.f*float3(q)+.5f)*g.origin.w);
    dist[q.x+n.x*(q.y+n.y*q.z)]=value<.1f?0.h:9.h;
}
kernel void sweepRim(constant Layout &g,device const half *src,device half *dst,
                      uint3 q [[thread_position_in_grid]]) {
    uint3 n=g.dims.xyz/2;
    uint y=n.x,z=y*n.y,i=q.x+y*q.y+z*q.z;
    float old=src[i];
    if(old==0 || any(q==0) || any(q==n-1)) { dst[i]=src[i];return; }
    float x0=min(src[i-1],src[i+1]),x1=min(src[i-y],src[i+y]),x2=min(src[i-z],src[i+z]);
    float a=min(x0,min(x1,x2)),c=max(x0,max(x1,x2)),b=x0+x1+x2-a-c;
    float d=a+1;
    if(d>b) d=.5f*(a+b+sqrt(max(0.f,2-(a-b)*(a-b))));
    if(d>c) d=(a+b+c+sqrt(max(0.f,3-(a-b)*(a-b)-(a-c)*(a-c)-(b-c)*(b-c))))/3;
    dst[i]=half(min(old,d));
}
kernel void innerProfile(constant Layout &g,device const float *warped,device float *density,
                          device const half *dist,uint3 q [[thread_position_in_grid]]) {
    uint i=voxelIndex(q,g);
    float value=warped[i];
    if(value==0) {density[i]=0;return;}
    uint3 n=g.dims.xyz/2;
    float3 p=clamp(float3(q)*.5f-.25f,0.f,float3(n)-1.001f);
    uint3 u=uint3(p);
    uint y=n.x,z=y*n.y,j=u.x+y*u.y+z*u.z;
    float3 f=fract(p);
    float4 a=float4(dist[j],dist[j+y],dist[j+z],dist[j+y+z]);
    ++j;
    float4 b=float4(dist[j],dist[j+y],dist[j+z],dist[j+y+z]);
    float4 w=mix(a,b,f.x);
    float depth=(mix(mix(w.x,w.y,f.y),mix(w.z,w.w,f.y),f.z)-.5f)*2*g.origin.w;
    density[i]=mix(value,.5f,saturate((depth-.8f)/.8f));
}

// Nearest seeded cell center (F1). Jitter of +/-0.20 bounds the distance
// to our own center by 0.7 sqrt(3), less than the 1.3 minimum outside 3^3.
float cellDistance(float3 p, uint seed, bool box) {
    int3 base=int3(floor(p));
    float best=2.f;
    for(int i=0;i<27;i++) {
        int3 c=base+int3(i%3,(i/3)%3,i/9)-1;
        uint h=as_type<uint>(c.x)*1597334677u ^ as_type<uint>(c.y)*3812015801u ^
               as_type<uint>(c.z)*2798796415u ^ seed;
        h=(h^(h>>16))*2246822519u;
        h=(h^(h>>13))*3266489917u;
        h^=h>>16;
        float3 jitter=float3(uint3(h,h>>8,h>>16)&255u)*(.4f/255.f)-.2f;
        float3 r=abs(p-float3(c)-.5f-jitter);
        best=min(best,box?max(r.x,max(r.y,r.z)):dot(r,r));
    }
    return box?best:sqrt(best);
}

// Up to six octaves of signed turbulence. Fade frequencies above the grid's
// usable bandwidth so the last pass doesn't introduce voxel-scale specks.
float fractal(float3 p,uint seed,float footprint,uint detail) {
    float value=0.f, weight=1.f, sum=0.f;
    for(uint i=0;i<detail;++i) {
        float w=weight*(1.f-smoothstep(.28f,.65f,footprint));
        if(w==0.f) break;
        value+=w*noise3(p,seed);
        sum+=w;
        footprint*=2.01234f;
        p*=2.01234f;
        weight*=.5f;
    }
    return value/max(sum,.001f);
}

enum Basis { Dual, Round, Box, Hybrid, Caps };
float relief(float3 x,uint seed,float footprint,uint basis,float distortion,uint detail) {
    // Coarse distortion bends the cell edges without defining the lobes.
    float3 u=x+distortion*warp(x*.72f);
    if(basis==Dual) {
        float n=max(fractal(u,seed,footprint,detail),fractal(u,seed+10,footprint,detail));
        // Symmetric gain curve, then subtract the density offset.
        float t=clamp(.5f+.5f*n,0.f,1.f);
        return (t<.5f ? 2*t*t : 1-2*(1-t)*(1-t))-.25f;
    }
    bool box=basis==Box;
    float r=cellDistance(u,seed,box);
    float bump=box ? 1.95f*(.39f-r) : 1.55f*(.50f-r);
    if(basis==Caps) {
        // A rounded radial cap has a flat crest and a steep edge.
        bump=1.12f*(.29f-r*r);
    }
    if(basis==Hybrid || basis==Caps)
        bump+=.42f*fractal(u*1.65f,seed+21,footprint*1.65f,detail);
    return .36f+bump;
}

// Re-evaluate the inward normal after each displacement. This approximates
// the feedback loop without rebuilding an exact SDF between octaves.
// settings = basis, initial wavelength, amplitude, domain warp.
kernel void displace(constant Layout &g, device const float *src, device float *dst,
                     constant float4 &settings, constant uint &level, constant uint &moving, constant uint &detail,
                     texture3d<half> rest [[texture(0)]], uint3 q [[thread_position_in_grid]]) {
    uint i=voxelIndex(q,g);
    float3 p=world(q,g);
    float depth=level?src[i]:min(src[i],p.y-.05f);
    float scale=exp2(-float(level));
    float size=settings.y*scale, amplitude=settings.z*scale;
    float band=1.f-smoothstep(1.25f*amplitude,2.f*amplitude+.25f,abs(depth));
    if(band==0 || any(q==0) || any(q==g.dims.xyz-1)) { dst[i]=depth;return; }

    float3 material=p;
    if(moving) {
        constexpr sampler s(coord::normalized,filter::linear,address::clamp_to_edge);
        material+=float3(rest.sample(s,(float3(q)+.5f)/float3(g.dims.xyz)).xyz)*smoothstep(2.f,4.f,p.y);
    }
    float3 x=material/size;
    // Reorient the finer lattices to break up stacked rows.
    if(level&1) x=x.yzx-2.f*dot(x.yzx,float3(2,1,-2))*float3(2,1,-2)/9.f;
    float shift=band*amplitude*relief(x,93u+level*173u,g.origin.w/size,uint(settings.x),settings.w,detail);
    uint y=g.dims.x,z=y*g.dims.y;
    float3 grad=float3(src[i+1]-src[i-1],src[i+y]-src[i-y],src[i+z]-src[i-z]);
    if(!level && p.y-.05f<src[i]) grad=float3(0,1,0);
    float3 back=p+shift*grad/max(length(grad),.0001f);
    float sampled=fieldAt(src,g,back);
    if(!level) sampled=min(sampled,back.y-.05f);
    // Bound overshoot at seams where the closest sphere changes.
    dst[i]=depth+clamp(sampled-depth,shift-.35f*abs(shift),shift+.35f*abs(shift));
}

// Only the original bank and tower guides contribute. A broad Gaussian
// blends their translations without injecting rotation or scale from buds.
kernel void guideField(constant Layout &g,device const Transform *poses,
                       texture3d<half,access::write> rest [[texture(0)]],
                       uint3 q [[thread_position_in_grid]]) {
    float3 p=g.origin.xyz+g.origin.w*(float3(q)*4.f+1.5f);
    float3 sum=0;
    float weight=0;
    for(uint j=0;j<48;++j) {
        Transform a=poses[j];
        float3 r=p-a.current.xyz;
        float w=exp2(-dot(r,r)/10.f);
        sum+=w*(a.rest.xyz-a.current.xyz);
        weight+=w;
    }
    rest.write(half4(half3(sum/max(weight,1.e-12f)),1),q);
}

// Standalone exposed-surface study. Use the same normalized bins and
// smooth union order as Surface.hpp. No noise, clipping plane or wisps.
kernel void surfaceDensity(constant Layout &g, device const float4 *balls,
                           device const uint *offset, device const uint *indices,
                           device float *density, constant float2 &params,
                           uint3 q [[thread_position_in_grid]]) {
    uint i=voxelIndex(q,g);
    float3 p=(float3(q)+.5f-.5f*float3(g.dims.xyz))*params.x;
    if(any(abs(p)>=3.f)){density[i]=0;return;}
    uint3 b=min(uint3((p+3.f)*8.f),47u);
    uint tile=b.x+48*(b.y+48*b.z);
    float d=-10.f;
    for(uint j=offset[tile];j<offset[tile+1];j++){
        float4 a=balls[indices[j]];
        float s=a.w-length(p-a.xyz);
        float k=a.w*params.y;
        float h=max(0.f,k-abs(d-s));
        d=max(d,s)+(k>0?.25f*h*h/k:0.f);
        if(d>params.x)break;
    }
    density[i]=smoothstep(-.65f*params.x,.65f*params.x,d);
}
