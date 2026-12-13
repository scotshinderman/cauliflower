#include <metal_stdlib>
using namespace metal;
struct Grid { uint4 size; float4 inv; float inverseScaleHeight; }; // inverse spacings and inverse timestep
uint index3(uint3 p,uint3 n) { return p.x+n.x*(p.y+n.y*p.z); }
int3 neighbor(int3 p,int3 n) {
    return int3((p.x+n.x)%n.x,(p.y+n.y)%n.y,clamp(p.z,0,n.z-1));
}
float at(device const float *v,int3 p,int3 n) { return v[index3(uint3(neighbor(p,n)),uint3(n))]; }
float densityAtLevel(float k,constant Grid &g) {
    return exp(-k*g.inverseScaleHeight/g.inv.z);
}
float laplace(device const float *v,int3 p,constant Grid &g,thread float &diagonal) {
    int3 n=int3(g.size.xyz);
    float center=at(v,p,n), value=0; diagonal=0;
    for(uint a=0;a<3;++a) {
        int3 e=0; e[a]=1;
        float weight=g.inv[a]*g.inv[a];
        float low=weight*densityAtLevel(p.z+(a==2 ? 0.f : .5f),g);
        float high=weight*densityAtLevel(p.z+(a==2 ? 1.f : .5f),g);
        value+=low*(at(v,p-e,n)-center)+high*(at(v,p+e,n)-center);
        if(n[a]>1) diagonal-=low*(a<2 || p.z>0)+high*(a<2 || p.z+1<n.z);
    }
    return value;
}
kernel void operatorStep(constant Grid &g [[buffer(0)]],device const float *p [[buffer(1)]],
    device const float *rhs [[buffer(2)]],device float *out [[buffer(3)]],
    constant uint &smooth [[buffer(4)]],uint3 t [[thread_position_in_grid]]) {
    if(any(t>=g.size.xyz)) return;
    uint i=index3(t,g.size.xyz); float diag;
    float r=rhs[i]-laplace(p,int3(t),g,diag);
    out[i]=smooth ? p[i]+(diag!=0 ? (2.f/3.f)*r/diag : 0) : r;
}
kernel void restrictResidual(constant Grid &g [[buffer(0)]],device const float *fine [[buffer(1)]],
    device float *rhs [[buffer(2)]],device float *p [[buffer(3)]],constant uint4 &fn [[buffer(4)]],
    uint3 t [[thread_position_in_grid]]) {
    uint3 n=g.size.xyz; if(any(t>=n)) return;
    uint3 stride=fn.xyz/n;
    float sum=0;
    for(uint z=0;z<stride.z;++z) for(uint y=0;y<stride.y;++y) for(uint x=0;x<stride.x;++x)
        sum+=fine[index3(t*stride+uint3(x,y,z),fn.xyz)];
    uint i=index3(t,n); rhs[i]=sum/float(stride.x*stride.y*stride.z); p[i]=0;
}
kernel void prolong(constant Grid &g [[buffer(0)]],device const float *coarse [[buffer(1)]],
    device float *fine [[buffer(2)]],constant uint4 &cn [[buffer(3)]],uint3 t [[thread_position_in_grid]]) {
    if(any(t>=g.size.xyz)) return;
    float3 pos=(float3(t)+.5f)*float3(cn.xyz)/float3(g.size.xyz)-.5f;
    int3 base=int3(floor(pos)); float3 frac=fract(pos);
    float sum=0;
    for(int z=0;z<2;++z) for(int y=0;y<2;++y) for(int x=0;x<2;++x) {
        float3 w=select(1-frac,frac,bool3(x,y,z));
        sum+=w.x*w.y*w.z*at(coarse,base+int3(x,y,z),int3(cn.xyz));
    }
    fine[index3(t,g.size.xyz)]+=sum;
}
kernel void divergence(constant Grid &g [[buffer(0)]],device const float *u [[buffer(1)]],
    device const float *v [[buffer(2)]],device const float *w [[buffer(3)]],
    device float *rhs [[buffer(4)]],uint3 t [[thread_position_in_grid]]) {
    uint3 n=g.size.xyz; if(any(t>=n)) return;
    uint3 x=uint3(1,0,0),y=x.zxy,z=x.yzx;
    rhs[index3(t,n)]=g.inv.w*(densityAtLevel(t.z+.5f,g)*(g.inv.x*(u[index3(t+x,n+x)]-u[index3(t,n+x)])
        +g.inv.y*(v[index3(t+y,n+y)]-v[index3(t,n+y)]))
        +g.inv.z*(densityAtLevel(t.z+1.f,g)*w[index3(t+z,n+z)]-densityAtLevel(t.z,g)*w[index3(t,n+z)]));
}
kernel void correctFace(constant Grid &g [[buffer(0)]],device const float *p [[buffer(1)]],
    device float *face [[buffer(2)]],constant uint &axis [[buffer(3)]],uint3 t [[thread_position_in_grid]]) {
    uint3 e=0; e[axis]=1; uint3 n=g.size.xyz;
    if(any(t>=n+e)) return;
    uint i=index3(t,n+e);
    if(axis==2 && (t.z==0 || t.z==n.z)) {face[i]=0; return;}
    face[i]-=(at(p,int3(t),int3(n))-at(p,int3(t)-int3(e),int3(n)))*g.inv[axis]/g.inv.w;
}

// Dry thermal experiment. The normal velocity on the vertical walls is zero.
float faceValue(device const float *v,int3 t,int3 n,uint component) {
    int3 size=n;
    size[component]++;
    t.xy=(t.xy+n.xy)%n.xy;
    t.z=clamp(t.z,0,size.z-1);
    return v[index3(uint3(t),uint3(size))];
}
kernel void thermalMomentum(constant Grid &g [[buffer(0)]],device const float *u [[buffer(1)]],
    device const float *v [[buffer(2)]],device const float *w [[buffer(3)]],
    device const float *buoyancy [[buffer(4)]],device float *out [[buffer(5)]],
    constant uint &component [[buffer(6)]],uint3 id [[thread_position_in_grid]]) {
    int3 n=int3(g.size.xyz), t=int3(id), e=0; e[component]=1;
    if(any(t>=n+e)) return;
    uint i=index3(id,uint3(n+e));
    if(component==2 && (t.z==0 || t.z==n.z)) {out[i]=0;return;}
    device const float *vel[3]={u,v,w};
    float center=faceValue(vel[component],t,n,component);
    float tendency=component==2 ? .5f*(at(buoyancy,t,n)+at(buoyancy,t-e,n)) : 0;
    for(uint a=0;a<3;++a) {
        int3 offset=0; offset[a]=1;
        float speed=center;
        if(a!=component) {
            speed=.25f*(faceValue(vel[a],t,n,a)+faceValue(vel[a],t-e,n,a)
                       +faceValue(vel[a],t+offset,n,a)+faceValue(vel[a],t-e+offset,n,a));
        }
        float delta=speed>=0 ? center-faceValue(vel[component],t-offset,n,component)
                             : faceValue(vel[component],t+offset,n,component)-center;
        tendency-=speed*g.inv[a]*delta;
    }
    out[i]=center+tendency/g.inv.w;
}
// Upwind interface state with a minmod slope and a directional half-step predictor.
float scalarFace(device const float *field,int3 rightCell,int3 axis,int3 n,float courant) {
    int3 donor=courant>=0 ? rightCell-axis : rightCell;
    float q=at(field,donor,n);
    float dl=q-at(field,donor-axis,n), dr=at(field,donor+axis,n)-q;
    float slope=dl*dr>0 ? copysign(min(abs(dl),abs(dr)),dl) : 0;
    return q+.5f*(sign(courant)-courant)*slope;
}
kernel void thermalScalar(constant Grid &g [[buffer(0)]],device const float *u [[buffer(1)]],
    device const float *v [[buffer(2)]],device const float *w [[buffer(3)]],
    device const float *b [[buffer(4)]],device float *out [[buffer(5)]],
    uint3 id [[thread_position_in_grid]]) {
    int3 t=int3(id),n=int3(g.size.xyz); if(any(t>=n)) return;
    device const float *vel[3]={u,v,w};
    float center=at(b,t,n), divFlux=0;
    float rho=densityAtLevel(t.z+.5f,g);
    for(uint a=0;a<3;++a) {
        int3 e=0;e[a]=1;
        float low=faceValue(vel[a],t,n,a),high=faceValue(vel[a],t+e,n,a);
        float left=low*(low>=0 ? at(b,t-e,n) : center);
        float right=high*(high>=0 ? center : at(b,t+e,n));
        if(g.size.w!=0) {
            float dtOverDx=g.inv[a]/g.inv.w;
            left=low*scalarFace(b,t,e,n,low*dtOverDx);
            right=high*scalarFace(b,t+e,e,n,high*dtOverDx);
        }
        if(a==2) {
            left*=densityAtLevel(t.z,g); right*=densityAtLevel(t.z+1.f,g);
        } else {left*=rho;right*=rho;}
        divFlux+=g.inv[a]*(right-left);
    }
    out[index3(id,g.size.xyz)]=center-divFlux/(rho*g.inv.w);
}

// thetaL = temperature anomaly - (Lv/cp)*liquid. Together with total water
// it conserves the linear moist enthalpy used in this experiment.
kernel void adjustMoist(constant Grid &g [[buffer(0)]],device const float *thetaL [[buffer(1)]],
    device const float *water [[buffer(2)]],device float *b [[buffer(3)]],
    device float *liquid [[buffer(4)]],uint3 id [[thread_position_in_grid]]) {
    if(any(id>=g.size.xyz)) return;
    uint i=index3(id,g.size.xyz);
    float qt=water[i],theta=thetaL[i],z=(id.z+.5f)/g.inv.z;
    float sat=.016f*exp(-z/1500.f), heat=2490.f;
    float lo=0,hi=max(0.f,qt-sat*exp(.06f*theta));
    for(int j=0;j<18;++j) {
        float mid=.5f*(lo+hi);
        if(mid+sat*exp(.06f*(theta+heat*mid))<qt) lo=mid; else hi=mid;
    }
    float ql=.5f*(lo+hi);
    liquid[i]=ql;
    b[i]=9.81f*((theta+heat*ql)/300.f+.61f*(qt-ql-(g.size.w==3?.90f:(g.size.w==2?.54f:.83f))*sat)-ql);
}

// SCMS profiles contain environmental theta, specific humidity, Exner pressure and pressure (Pa).
kernel void scmsAdjust(constant Grid &g [[buffer(0)]],device const float *thetaL [[buffer(1)]],
    device const float *qt [[buffer(2)]],device const float4 *profiles [[buffer(3)]],
    device float *buoyancy [[buffer(4)]],device float *liquid [[buffer(5)]],uint3 t [[thread_position_in_grid]]) {
    if(any(t>=g.size.xyz)) return;
    uint i=index3(t,g.size.xyz);float4 env=profiles[t.z];
    float theta=thetaL[i]+300, dryT=theta*env.z;
    float lo=0,hi=qt[i];
    for(uint j=0;j<20;++j) {
        float q=.5f*(lo+hi),temp=dryT+2490*q;
        float e=611.2f*exp(17.67f*(temp-273.15f)/(temp-29.65f));
        float qs=.622f*e/(env.w-.378f*e);
        if(q+qs>qt[i]) hi=q; else lo=q;
    }
    float ql=lo;
    liquid[i]=ql;
    buoyancy[i]=9.81f*((theta+2490*ql/env.z-env.x)/env.x+.61f*(qt[i]-ql-env.y)-ql);
}

kernel void stormState(constant Grid &g [[buffer(0)]],device const float *thetaL [[buffer(1)]],
    device const float *qt [[buffer(2)]],device const float4 *profile [[buffer(3)]],
    device float *b [[buffer(4)]],device float *liquid [[buffer(5)]],constant uint &liquidLoading [[buffer(6)]],uint3 t [[thread_position_in_grid]]) {
    if(any(t>=g.size.xyz)) return;
    uint i=index3(t,g.size.xyz);
    float4 env=profile[t.z];
    float dryT=thetaL[i]*env.y,lo=0,hi=qt[i];
    for(uint j=0;j<18;++j) {
        float l=.5f*(lo+hi),c=dryT+2490*l-273.15f;
        float qs=380.16f/env.z*exp(17.67f*c/(c+243.5f));
        if(l+qs>qt[i]) hi=l; else lo=l;
    }
    liquid[i]=lo;
    float rv=qt[i]-lo;
    // Condensate adds parcel mass without contributing gas pressure.
    float massRatio=(1+rv*(28.96f/18.02f))/(1+(liquidLoading ? qt[i] : rv));
    b[i]=9.81f*(massRatio*(dryT+2490*lo)/env.x-1)-env.w;
}
float3 centerWind(device const float *u,device const float *v,device const float *w,int3 t,int3 n) {
    t=neighbor(t,n);
    return .5f*float3(faceValue(u,t,n,0)+faceValue(u,t+int3(1,0,0),n,0),
                      faceValue(v,t,n,1)+faceValue(v,t+int3(0,1,0),n,1),
                      faceValue(w,t,n,2)+faceValue(w,t+int3(0,0,1),n,2));
}
kernel void stormCurl(constant Grid &g [[buffer(0)]],device const float *u [[buffer(1)]],
    device const float *v [[buffer(2)]],device const float *w [[buffer(3)]],
    device float4 *out [[buffer(4)]],uint3 id [[thread_position_in_grid]]) {
    int3 n=int3(g.size.xyz),t=int3(id);if(any(t>=n))return;
    float3 deriv[3];
    for(uint a=0;a<3;++a){int3 e=0;e[a]=1;
        deriv[a]=.5f*g.inv[a]*(centerWind(u,v,w,t+e,n)-centerWind(u,v,w,t-e,n));}
    float3 curl=float3(deriv[1].z-deriv[2].y,deriv[2].x-deriv[0].z,deriv[0].y-deriv[1].x);
    out[index3(id,g.size.xyz)]=float4(curl,length(curl));
}
float3 confinement(device const float4 *curl,int3 t,constant Grid &g){
    int3 n=int3(g.size.xyz);t=neighbor(t,n);float3 grad;
    for(uint a=0;a<3;++a){int3 e=0;e[a]=1;
        grad[a]=.5f*g.inv[a]*(curl[index3(uint3(neighbor(t+e,n)),uint3(n))].w
                     -curl[index3(uint3(neighbor(t-e,n)),uint3(n))].w);}
    return cross(grad/max(length(grad),1e-9f),curl[index3(uint3(t),uint3(n))].xyz);
}
kernel void stormConfine(constant Grid &g [[buffer(0)]],device const float4 *curl [[buffer(1)]],
    device float *face [[buffer(2)]],constant uint &axis [[buffer(3)]],uint3 id [[thread_position_in_grid]]) {
    int3 n=int3(g.size.xyz),t=int3(id),e=0;e[axis]=1;if(any(t>=n+e))return;
    if(axis==2&&(t.z==0||t.z==n.z))return;
    float spacing=pow(1.f/(g.inv.x*g.inv.y*g.inv.z),1.f/3);
    face[index3(id,uint3(n+e))]+=.5f*.06f*spacing/g.inv.w*(confinement(curl,t,g)[axis]+confinement(curl,t-e,g)[axis]);
}

// Strain-rate Smagorinsky closure on the free-convection MAC mesh.
kernel void freeViscosity(constant Grid &g, device const float *u, device const float *v,
    device const float *w, device float *nu, uint3 id [[thread_position_in_grid]]) {
    int3 t=int3(id),n=int3(g.size.xyz); if(any(t>=n))return;
    device const float *vel[3]={u,v,w};
    float3 grad[3];
    for(uint a=0;a<3;++a){
        int3 e=0;e[a]=1;
        grad[a]=.5f*g.inv[a]*(centerWind(u,v,w,t+e,n)-centerWind(u,v,w,t-e,n));
        grad[a][a]=g.inv[a]*(faceValue(vel[a],t+e,n,a)-faceValue(vel[a],t,n,a));
    }
    float strain2=0;
    for(uint a=0;a<3;++a)for(uint b=0;b<3;++b){
        float s=.5f*(grad[a][b]+grad[b][a]);strain2+=2*s*s;
    }
    float length=.17f*pow(1/(g.inv.x*g.inv.y*g.inv.z),1.f/3.f);
    nu[index3(id,g.size.xyz)]=length*length*sqrt(strain2);
}
float mcSlope(float a,float b){
    return a*b>0 ? copysign(min(.5f*abs(a+b),2*min(abs(a),abs(b))),a) : 0;
}
kernel void freeMomentum(constant Grid &g,device const float *u,device const float *v,
    device const float *w,device const float *b,device const float *nu,device float *out,
    constant uint &c,uint3 id [[thread_position_in_grid]]){
    int3 t=int3(id),n=int3(g.size.xyz),ec=0;ec[c]=1;
    if(any(t>=n+ec))return;
    uint idx=index3(id,uint3(n+ec));
    if(c==2 && (t.z==0 || t.z==n.z)){out[idx]=0;return;}
    device const float *vel[3]={u,v,w};
    float tendency=c==2?.5f*(at(b,t,n)+at(b,t-ec,n)):0;
    for(uint a=0;a<3;++a){
        int3 e=0;e[a]=1;
        for(int side=0;side<=1;++side){
            int3 r=t+side*e,p=r-e;
            if(a==2 && c!=2 && (r.z==0 || r.z==n.z))continue;
            float speed=.5f*(faceValue(vel[a],r,n,a)+faceValue(vel[a],r-ec,n,a));
            int3 donor=speed>=0?p:r;
            float center=faceValue(vel[c],donor,n,c);
            float slope=mcSlope(center-faceValue(vel[c],donor-e,n,c),faceValue(vel[c],donor+e,n,c)-center);
            float flux=speed*(center+.5f*(sign(speed)-speed*g.inv[a]/g.inv.w)*slope);
            float viscosity=c==a?at(nu,p,n):.25f*(at(nu,p,n)+at(nu,r,n)+at(nu,p-ec,n)+at(nu,r-ec,n));
            float strain=g.inv[a]*(faceValue(vel[c],r,n,c)-faceValue(vel[c],p,n,c))
                       +g.inv[c]*(faceValue(vel[a],r,n,a)-faceValue(vel[a],r-ec,n,a));
            tendency+=(side?-1:1)*g.inv[a]*(flux-viscosity*strain);
        }
    }
    out[idx]=faceValue(vel[c],t,n,c)+tendency/g.inv.w;
}
kernel void freeScalar(constant Grid &g,device const float *u,device const float *v,device const float *w,
    device const float *q,device const float *nu,device float *out,uint3 id [[thread_position_in_grid]]){
    int3 t=int3(id),n=int3(g.size.xyz);if(any(t>=n))return;
    device const float *vel[3]={u,v,w};float tend=0;
    for(uint a=0;a<3;++a){int3 e=0;e[a]=1;
        for(int side=0;side<=1;++side){
            int3 r=t+side*e,p=r-e;
            float speed=faceValue(vel[a],r,n,a);
            int3 donor=speed>=0?p:r;float center=at(q,donor,n);
            float slope=mcSlope(center-at(q,donor-e,n),at(q,donor+e,n)-center);
            float flux=speed*(center+.5f*(sign(speed)-speed*g.inv[a]/g.inv.w)*slope)
                -.5f*(at(nu,p,n)+at(nu,r,n))/.7f*g.inv[a]*(at(q,r,n)-at(q,p,n));
            tend+=(side?-1:1)*g.inv[a]*flux;
        }
    }
    out[index3(id,g.size.xyz)]=at(q,t,n)+tend/g.inv.w;
}

// Impart a local vertical impulse on internal MAC faces before projection.
// The moving surface heat flux selects the active feeder.
kernel void pyroLift(constant Grid &g,device const float *heat,device float *w,
                     uint3 id [[thread_position_in_grid]]){
    if(any(id>=g.size.xyz) || id.z==0)return;
    float z=float(id.z)/g.inv.z;
    if(z>=320)return;
    float envelope=sin(M_PI_F*z/320.f);
    float source=max(0.f,heat[id.x+id.y*g.size.x]/.32f-.45f);
    w[index3(id,g.size.xyz+uint3(0,0,1))]+=.09f*source*envelope*envelope/g.inv.w;
}

// adjustMoist replaces buoyancy each step after momentum and projection.
kernel void pulseBuoyancy(device float *b, device const float *a0, device const float *a1,
                          device const float *a2, device const float *a3,
                          constant float4 &weights, uint i [[thread_position_in_grid]]) {
    b[i]+=dot(weights,float4(a0[i],a1[i],a2[i],a3[i]));
}
