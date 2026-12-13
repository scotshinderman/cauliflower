#include <metal_stdlib>
using namespace metal;

// Distances are metres, negative inside. w stores the inherited puff amplitude.
struct Params { uint4 dims; float4 controls; uint4 animation; };
uint indexOf(int3 q, uint3 dims) {
    q=clamp(q,int3(0),int3(dims)-1);
    return q.x+dims.x*(q.y+dims.y*q.z);
}
float hash3(int3 p, uint seed) {
    uint h=as_type<uint>(p.x)*1597334677u ^ as_type<uint>(p.y)*3812015801u ^
           as_type<uint>(p.z)*2798796415u ^ seed;
    h=(h^(h>>16))*2246822519u;
    return float(h^(h>>13))*(1.f/4294967296.f);
}
float ellipsoid(float3 p,float3 radii) {
    float3 q=p/radii;
    return length(q)*(length(q)-1)/max(length(q/radii),.0001f);
}
float blend(float a,float b,float width) {
    float h=max(width-abs(a-b),0.f)/width;
    return min(a,b)-h*h*width*.25f;
}
// Hold the crest adjacent to the advancing rim at its early pose.
float shoulderTime(constant Params &s) {
    // Ease the underlying shoulder to rest while the independently driven rim advances.
    float t=s.controls.y;
    if(!s.animation.x || t<=.16f) return t;
    float u=saturate((t-.16f)/.20f);
    return .16f+.20f*(u-.5f*u*u);
}
// Artist-defined large forms. The right shoulder swells and lifts into the bank.
kernel void base(device float2 *dst, constant Params &s, uint3 id [[thread_position_in_grid]]) {
    float3 p=(float3(id)+.5f)*s.controls.x;
    float t=shoulderTime(s);
    float d=ellipsoid(p-float3(1040,850,430),float3(880,495,275));
    d=blend(d,ellipsoid(p-float3(660,880,630),float3(390,300,285)),135);
    d=blend(d,ellipsoid(p-float3(1020,860,775),float3(385,320,395)),110);
    d=blend(d,ellipsoid(p-float3(1230+55*t,730,830+245*t),
                         float3(210+65*t,185+40*t,220+95*t)),90);
    dst[indexOf(int3(id),s.dims.xyz)]=float2(d,1);
}
float3 gradient(device const float2 *a,int3 q,uint3 n,float dx) {
    int3 ex=int3(1,0,0),ey=ex.zxy,ez=ex.yzx;
    return float3(a[indexOf(q+ex,n)].x-a[indexOf(q-ex,n)].x,
                  a[indexOf(q+ey,n)].x-a[indexOf(q-ey,n)].x,
                  a[indexOf(q+ez,n)].x-a[indexOf(q-ez,n)].x)/ (2*dx);
}
float puff(float3 p,uint seed) {
    int3 cell=int3(floor(p));
    float best=0;
    for(int z=-1;z<=1;++z) for(int y=-1;y<=1;++y) for(int x=-1;x<=1;++x) {
        int3 k=cell+int3(x,y,z);
        float3 center=float3(k)+.12f+.76f*float3(hash3(k,seed),hash3(k,seed+17),hash3(k,seed+31));
        float3 r=p-center;
        best=max(best,1.f-dot(r,r)/.89f);
    }
    return best*best;
}
// Locate the coarse right rim at a rising shoulder height along a camera-visible section.
kernel void locateRim(device const float2 *field, device float4 *anchor, constant Params &s) {
    float t=s.controls.y, dx=s.controls.x;
    float3 p=float3(1230,735,990+220*shoulderTime(s)+90*t), dir=float3(.94f,.342f,0);
    float previous=0, lastCrossing=0;
    for(int j=0;j<=110;++j) {
        float distance=j*4.f;
        int3 cell=int3((p+dir*distance)/dx);
        float d=field[indexOf(cell,s.dims.xyz)].x;
        if(previous<=0 && d>0) lastCrossing=distance-4+4*(-previous)/(d-previous);
        previous=d;
    }
    *anchor=float4(p+dir*lastCrossing,0);
}
float2 sampleField(device const float2 *a,float3 cell,uint3 n) {
    int3 lo=int3(floor(cell));
    float3 f=fract(cell);
    float2 value=0;
    for(int z=0;z<2;++z) for(int y=0;y<2;++y) for(int x=0;x<2;++x) {
        int3 offset=int3(x,y,z);
        float3 w=mix(1-f,f,float3(offset));
        value+=a[indexOf(lo+offset,n)]*(w.x*w.y*w.z);
    }
    return value;
}

// Invert a smooth local flow. Its peak follows the moving material during the swell.
float3 undoSwell(float3 p,float3 origin,float3 radii,float3 travel,float growth) {
    for(int k=5;k>=0;--k) {
        float stage=growth*(float(k)+.5f)/6;
        float3 r=(p-origin-stage*travel)/radii;
        float weight=exp(-dot(r,r)*1.4f);
        p-=travel*(growth/6*weight);
    }
    return p;
}
kernel void swell(device const float2 *a,device float2 *b,device const float4 *anchor,
                  constant Params &s,uint3 id [[thread_position_in_grid]]) {
    float dx=s.controls.x, t=s.controls.y;
    float3 p=(float3(id)+.5f)*dx;
    float3 core=anchor->xyz+float3(-104,-24,-24);
    float3 rise=float3(130,5,165);
    float parent=smoothstep(.05f,.77f,t);
    float child=smoothstep(.52f,.98f,t);
    // Backtrace in reverse order. Carry the existing shoulder surface over the growing core.
    p=undoSwell(p,core+rise*parent+float3(24,-10,80),float3(92,110,95),
                float3(31,-10,67),child);
    p=undoSwell(p,core,float3(211,224,209),rise,parent);
    // The small right-hand neighbor resides outside the central updraft.
    float extra=t-shoulderTime(s);
    float3 axis=float3(1165,665,1170);
    p=undoSwell(p,axis,float3(245,300,370),float3(22,0,302),extra);
    b[indexOf(int3(id),s.dims.xyz)]=sampleField(a,p/dx-.5f,s.dims.xyz);
}
kernel void displace(device const float2 *a,device float2 *b,device const float4 *anchor,constant Params &s,
                     uint3 id [[thread_position_in_grid]]) {
    int3 q=int3(id); uint3 n=s.dims.xyz; uint i=indexOf(q,n);
    float2 v=a[i]; float dx=s.controls.x,scale=s.controls.z,amp=s.controls.w;
    float added=0;
    if(s.animation.x==1 && s.dims.w>=2 && s.controls.y>0) {
        float parent=smoothstep(.04f,.66f,s.controls.y);
        float child=smoothstep(.63f,.99f,s.controls.y);
        float3 outward=float3(.78f,.20f,.59f);
        float3 center=anchor->xyz+outward*(-68.f+137.f*parent);
        float radius=54.f+83.f*parent;
        float3 pos=(float3(id)+.5f)*dx;
        float sphere;
        float gain;
        if(s.dims.w==2) {
            sphere=length(pos-center)-radius;
            gain=parent;
        } else {
            float3 crest=normalize(float3(.29f,-.27f,.92f));
            sphere=length(pos-(center+crest*(radius-37.f+57.f*child)))-(31.f+31.f*child);
            gain=child;
        }
        added=gain*(v.x-blend(v.x,sphere,30.f));
    }
    float maxDisp=amp;
    if(s.animation.x==2 && s.dims.w==3) maxDisp*=1.f+.55f*smoothstep(.05f,.49f,s.controls.y);
    if(s.animation.x==2 && s.dims.w==2) maxDisp+=90.f*smoothstep(.05f,.49f,s.controls.y);
    if(abs(v.x)>maxDisp+4*dx && added==0) { b[i]=v; return; }
    float3 g=gradient(a,q,n,dx);
    // Bound changes in the fine-scale lookup as nearby surface normals rotate.
    float projection=v.x;
    if(s.animation.y && s.dims.w>=3) {
        float limit=scale*.23f;
        float stable=limit*tanh(v.x/limit);
        float outside=smoothstep(150.f,340.f,abs((id.x+.5f)*dx-1190.f));
        projection=mix(v.x,stable,outside*smoothstep(0.f,.50f,s.controls.y));
    }
    float3 p=(float3(id)+.5f)*dx-projection*g/max(length(g),.001f);
    // Carry the pattern upwards where the shoulder is animated.
    float3 local=(p-float3(1280,730,1060))/float3(350,320,430);
    float follow=exp(-dot(local,local)) * shoulderTime(s);
    p-=follow*float3(55,0,245);
    float mask=smoothstep(360.f,790.f,p.z);
    float bump=puff(p/scale,s.dims.w*347u+29u);
    float strength=mix(.30f,1.f,mask)*mix(.10f,1.f,smoothstep(.12f,.78f,v.y));
    if(s.animation.x==2 && s.dims.w>=2) {
        float t=s.controls.y;
        float3 material=p-t*float3(17,-12,48);
        float crown=smoothstep(800.f,1100.f,p.z);
        float exposure=.5f+.5f*sin(material.x*.024f+material.z*.017f);
        strength=mix(strength,max(strength,(.27f+.30f*exposure)*mask),t*crown);
        // Broad daughter puffs strengthen at different times on exposed upper surfaces.
        // The existing cellular field carries their footprint into the next scale.
        if(s.dims.w==2 || s.dims.w==3) {
            float phase=.25f+.20f*sin(material.x*.015f+material.y*.01f);
            float growth=smoothstep(phase,phase+.44f,t)*crown;
            strength=mix(strength,max(strength,.77f),growth);
            strength*=1.f+growth*(s.dims.w==2 ? .95f : .55f);
        }
        if(s.dims.w==4) strength*=smoothstep(.02f,.7f,t)*crown;
    }
    b[i]=float2(v.x-max(added,amp*bump*strength),max(saturate(added/amp),bump*strength));
}
// Godunov reinitialization, using the displaced zero surface as sign reference.
kernel void redistance(device const float2 *a,device float2 *b,device const float2 *ref,
                       constant Params &s,uint3 id [[thread_position_in_grid]]) {
    int3 q=int3(id); uint3 n=s.dims.xyz; uint i=indexOf(q,n);
    float dx=s.controls.x,d=a[i].x,initial=ref[i].x;
    float sign0=initial/sqrt(initial*initial+dx*dx);
    float norm2=0;
    for(int axis=0;axis<3;++axis) {
        int3 e=0;e[axis]=1;
        float back=(d-a[indexOf(q-e,n)].x)/dx,forward=(a[indexOf(q+e,n)].x-d)/dx;
        float m=max(max(back*sign(sign0),-forward*sign(sign0)),0.f);
        norm2+=m*m;
    }
    b[i]=float2(d-.3f*dx*sign0*(sqrt(norm2)-1),a[i].y);
}
kernel void density(device const float2 *a,device float *out,constant Params &s,
                    uint3 id [[thread_position_in_grid]]) {
    float3 p=float3(id);
    // Three backward characteristic steps through a stationary vector-noise field.
    if(s.dims.w==5 || (s.animation.x!=2 && s.dims.w==4)) for(int k=0;k<3;++k) {
        float3 r=p*.21f;
        p-=.34f*float3(sin(r.y+.7f*sin(r.z))+sin(.67f*r.z),
                       sin(r.z+.8f*sin(r.x))+sin(.73f*r.x),
                       sin(r.x+.6f*sin(r.y))+sin(.79f*r.y));
    }
    int3 lo=int3(floor(p)); float3 f=fract(p); float d=0,phaseChange=0;
    for(int z=0;z<2;++z) for(int y=0;y<2;++y) for(int x=0;x<2;++x) {
        int3 offset=int3(x,y,z);
        float3 weight=mix(1-f,f,float3(offset));
        float2 cell=a[indexOf(lo+offset,s.dims.xyz)];
        float mass=weight.x*weight.y*weight.z;
        d+=cell.x*mass;
        if(s.animation.w) phaseChange+=cell.y*mass;
    }
    float amount=smoothstep(-5.f,29.f,-d);
    amount+=phaseChange<0 ? amount*phaseChange : phaseChange;
    out[indexOf(int3(id),s.dims.xyz)]=.012f*max(0.f,amount);
}

// Track the upper surface across a short depth interval in the saddle between crowns.
// Weight the exposed points continuously so a one-cell height change cannot switch lobes.
kernel void locateValley(device const float2 *field,device float4 *anchor,constant Params &s) {
    float dx=s.controls.x;
    float2 right=normalize(float2(2150,1400)),front=right.yx*float2(1,-1);
    float3 sum=0; float total=0;
    for(int j=-14;j<=14;++j) {
        float depth=j*12.f;
        float2 xy=float2(1024,800)+right*(314.f-depth*.093f)+front*depth;
        float dAbove=1;
        for(int k=int(s.dims.z)-1;k>0;--k) {
            float d=sampleField(field,float3(xy/dx-.5f,k),s.dims.xyz).x;
            if(d<=0) {
                float z=(k+.5f+d/(d-dAbove))*dx;
                float weight=exp((z-1450.f+depth*.15f)/24.f);
                sum+=weight*float3(xy,z); total+=weight;
                break;
            }
            dAbove=d;
        }
    }
    *anchor=float4(sum/max(total,1e-8f),0);
}

// Keep the lip motion and its two smaller patches in the same moving frame.
float3 rollOffset(float angle, float3 side, float3 up, float2 radii) {
    return radii.x*(1-cos(angle))*side+radii.y*sin(angle)*up;
}
float3 leadingEdge(float3 anchor, float phase, float3 side, float3 up) {
    return anchor-28.f*up+rollOffset(1.95f*phase+.32f*phase*phase,side,up,float2(66,78));
}
// Taper the correction on the inner flank to preserve the central crown.
float shoulderWeight(float3 p,float3 anchor) {
    float along=dot(p.xy-anchor.xy,normalize(float2(2150,1400)));
    return smoothstep(-87.f,2.f,along);
}

// A compact rising arc transports the already detailed surface. Radial expansion
// fattens the head, and local angular velocity rolls its forward edge down and out.
kernel void curlValley(device const float2 *a,device float2 *b,device const float4 *anchor,
                       constant Params &s,uint3 id [[thread_position_in_grid]]) {
    float dx=s.controls.x;
    float phase=smoothstep(.065f,.96f,s.controls.y);
    float3 pos=(float3(id)+.5f)*dx;
    float3 origin=anchor->xyz-float3(0,0,28);
    float3 side=normalize(float3(.92f,.24f,0)),up=float3(0,0,1);
    float3 axis=cross(up,side);
    uint idx=indexOf(int3(id),s.dims.xyz);
    if(phase==0 || distance(pos,origin)>(s.animation.y?410.f:340.f)) { b[idx]=a[idx]; return; }
    float2 radii=s.animation.y ? float2(66,78) : float2(92,123);
    float influence=s.animation.y ? shoulderWeight(pos,anchor->xyz) : 1.f;
    const int steps=16;
    for(int k=steps-1;k>=0;--k) {
        float u=phase*(k+.5f)/steps;
        float extra=s.animation.y ? .32f : 0.f;
        float angle=1.95f*u+extra*u*u;
        float angularSpeed=1.95f+2.f*extra*u;
        float3 center=origin+rollOffset(angle,side,up,radii);
        float3 r=pos-center;
        // Carry the shoulder into the roll so the cap has a broad, moving base.
        float spread=s.animation.y ? 1.22f+.22f*smoothstep(.12f,.78f,u) : 1.f;
        float radius=length(float3(dot(r,side)/102.f,dot(r,axis)/125.f,r.z/104.f))/spread;
        float weight=1-smoothstep(.32f,1.46f,radius);
        float3 velocity=angularSpeed*(radii.x*sin(angle)*side+radii.y*cos(angle)*up)
                        +(.65f*(1-u))*r+1.65f*u*cross(axis,r);
        pos-=phase/steps*weight*velocity*influence;
    }
    b[idx]=sampleField(a,pos/dx-.5f,s.dims.xyz);
}

// Daughters follow two patches of the rolling head. Each patch first broadens from
// beneath the skin, then moves outward carrying the same surface and density values.
kernel void growTips(device const float2 *a, device float2 *b, device const float4 *anchor,
                     constant Params &s,uint3 id [[thread_position_in_grid]]) {
    float dx=s.controls.x, phase=smoothstep(.065f,.96f,s.controls.y);
    float3 pos=(float3(id)+.5f)*dx;
    float3 side=normalize(float3(.92f,.24f,0)), up=float3(0,0,1);
    float3 across=cross(up,side);
    float3 head=leadingEdge(anchor->xyz,phase,side,up);
    uint idx=indexOf(int3(id),s.dims.xyz);
    if(phase<=.18f || distance(pos,head)>230.f) { b[idx]=a[idx]; return; }
    float influence=shoulderWeight(pos,anchor->xyz);
    float tilt=.66f*phase;
    float3 normal=cos(tilt)*up+sin(tilt)*side;
    float3 tangent=cos(tilt)*side-sin(tilt)*up;
    // Carry secondary motion with the lip. Evaluate the small-scale flow in
    // the rotating frame before undoing the two larger expansions.
    float3 offset=pos-head;
    float3 lip=float3(dot(offset,tangent),dot(offset,across),dot(offset,normal));
    float envelope=1.f-smoothstep(80.f,170.f,length(lip));
    float growth=smoothstep(.18f,.94f,phase);
    float3 flowPoint=(lip-float3(7,-6,19)*growth)/58.f;
    float relief=puff(flowPoint,1081u)+.47f*puff(flowPoint*1.79f,2053u);
    pos-=normal*influence*envelope*growth*(relief-.25f)*30.f;
    for(int j=1;j>=0;--j) {
        // Offset in depth as well as along the lip to keep the roots distinct.
        float3 root=head+(j==0?-64.f:19.f)*tangent+(j==0?-30.f:19.f)*across+28.f*normal;
        float expansion=j==0?smoothstep(.18f,.68f,phase):smoothstep(.43f,1.f,phase);
        float3 travel=j==0?(-9.f*tangent+43.f*normal):(19.f*tangent+34.f*normal);
        for(int k=7;k>=0;--k) {
            float u=expansion*(k+.5f)/8.f;
            float3 r=pos-(root+u*travel);
            float radius=length(float3(dot(r,tangent)/55.f,dot(r,across)/73.f,dot(r,normal)/58.f));
            float weight=1.f-smoothstep(.17f,1.55f,radius);
            pos-=expansion/8.f*influence*weight*(travel+.68f*r);
        }
    }
    b[idx]=sampleField(a,pos/dx-.5f,s.dims.xyz);
}

// A stretched distance field otherwise gives the optical edge of a stretched sheet.
// Restore metre-scale density falloff only where the leading edge is being deformed.
kernel void tipDistance(device const float2 *a,device float2 *b,device const float4 *anchor,
                        constant Params &s,uint3 id [[thread_position_in_grid]]) {
    float dx=s.controls.x,phase=smoothstep(.065f,.96f,s.controls.y);
    float3 side=normalize(float3(.92f,.24f,0)),up=float3(0,0,1);
    float3 head=leadingEdge(anchor->xyz,phase,side,up);
    uint idx=indexOf(int3(id),s.dims.xyz);
    float2 field=a[idx];
    float w=smoothstep(.18f,.67f,phase)*(1-smoothstep(90.f,162.f,distance((float3(id)+.5f)*dx,head)));
    w*=shoulderWeight((float3(id)+.5f)*dx,anchor->xyz);
    if(w>0 && abs(field.x)<64.f) {
        float g=length(gradient(a,int3(id),s.dims.xyz,dx));
        field.x/=mix(1.f,clamp(g,.35f,2.f),w*(1-smoothstep(40.f,64.f,abs(field.x))));
    }
    b[idx]=field;
}

// A translating Gaussian vortex ring and a sum of transverse waves.
// Distances in metres, time in fractions of the shot. The elliptical updraft
// spreads at the head and returns down the flanks.
float3 shoulderVelocity(float3 p,float t) {
    float3 q=p-float3(400,100,1135+285*t);
    float3 r=q/float3(310,335,300);
    float3 v=275.f*exp(-dot(r,r))*float3(q.xy*q.z/(300*300),1-dot(r.xy,r.xy));
    float3 eddies=0;
    for(uint i=0;i<18;++i) {
        float3 k=normalize(float3(hash3(int3(i,2,3),23),hash3(int3(i,5,6),37),
                                  hash3(int3(i,7,8),13))-.5f);
        float3 polarization=normalize(cross(k,float3(sin(3.7f*i),cos(2.3f*i),.15f)));
        float band=float(i/6);
        float frequency=.019f*exp2(band);
        float phase=6.283185f*hash3(int3(i,9,0),14092813u);
        eddies+=polarization*(32.f*exp2(-.85f*band)*sin(frequency*dot(k,q)+phase+t*(1.2f+band)));
    }
    return v+float3(42,0,116.f)+eddies*exp(-.5f*dot(r,r));
}

kernel void transportShoulder(device const float2 *initial,device const float2 *crown,
                              device float2 *out,constant Params &s,uint3 id [[thread_position_in_grid]]) {
    uint idx=indexOf(int3(id),s.dims.xyz);
    float dx=s.controls.x,t=s.controls.y;
    float3 world=(float3(id)+.5f)*dx;
    float2 right=normalize(float2(2150,1400)),front=float2(right.y,-right.x);
    float2 offset=world.xy-float2(1024,800);
    float3 p=float3(dot(offset,right),dot(offset,front),world.z);
    // The central crown follows the original animation. In the shoulder core
    // every sample comes from the opening volume via a midpoint backtrace.
    float w=smoothstep(202.f,298.f,p.x+.065f*p.y)*smoothstep(630.f,845.f,p.z)
            *(1-smoothstep(310.f,500.f,abs(p.y)))*(1-smoothstep(665.f,850.f,p.x));
    if(w==0) { out[idx]=crown[idx]; return; }
    const int steps=26;
    float dt=t/steps;
    for(int i=steps;i>0;--i) {
        float u=i*dt;
        float3 mid=p-.5f*dt*shoulderVelocity(p,u);
        p-=dt*shoulderVelocity(mid,u-.5f*dt);
    }
    float3 origin=float3(float2(1024,800)+right*p.x+front*p.y,p.z);
    float2 advected=sampleField(initial,origin/dx-.5f,s.dims.xyz);
    out[idx]=mix(crown[idx],advected,w);
}

float4 shoulderSample(device const float4 *history,float3 p,uint frame) {
    float3 cell=(p-float3(640,0,320))/16.f-.5f;
    int3 lo=int3(floor(cell));
    float3 f=fract(cell);
    float4 value=0;
    for(int z=0;z<2;++z) for(int y=0;y<2;++y) for(int x=0;x<2;++x) {
        int3 d=int3(x,y,z);
        float3 weight=mix(1-f,f,float3(d));
        value+=history[frame*96*96*96+indexOf(lo+d,uint3(96))]*weight.x*weight.y*weight.z;
    }
    return value;
}

kernel void feedbackRender(device const float2 *initial,device const float2 *crown,
                           device float2 *out,device const float4 *history,constant Params &s,
                           uint3 id [[thread_position_in_grid]]) {
    uint idx=indexOf(int3(id),s.dims.xyz);
    float3 p=(float3(id)+.5f)*s.controls.x;
    float2 right=normalize(float2(2150,1400)),front=float2(right.y,-right.x);
    float2 offset=p.xy-float2(1024,800);
    float x=dot(offset,right),y=dot(offset,front);
    float w=smoothstep(202.f,298.f,x+.065f*y)*smoothstep(630.f,845.f,p.z)
            *(1-smoothstep(310.f,500.f,abs(y)))*(1-smoothstep(665.f,850.f,x));
    if(w==0) { out[idx]=float2(crown[idx].x,0); return; }
    // Add the phase-change residual relative to a passive tracer transported
    // by the same solver. Retain the 8 m subcell shape of the control.
    float change=s.animation.w ? shoulderSample(history,p,s.animation.z).w : 0.f;
    // Follow the projected velocity snapshots to the original high-resolution surface.
    for(uint frame=s.animation.z;frame>0;--frame) {
        float dt=s.animation.w==2 ? 5.f : 72.f*(smoothstep(0.f,24.f,float(frame))-smoothstep(0.f,24.f,float(frame-1)));
        float3 v=shoulderSample(history,p,frame).xyz;
        float3 previous=shoulderSample(history,p-dt*v,frame-1).xyz;
        p-=.5f*dt*(v+previous);
    }
    float2 advected=sampleField(initial,p/s.controls.x-.5f,s.dims.xyz);
    out[idx]=float2(mix(crown[idx].x,advected.x,w),w*change);
}
