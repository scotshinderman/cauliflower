#ifndef RF_HEAT
#define RF_HEAT 15.f
#define RF_LATENT 115.f
#define RF_NOISE .1f
#define RF_F0 70.f
#endif
// State: theta_l minus 289 K and total water minus 9 g/kg. Face momentum
// uses the same reference mass flux as the pressure projection.
struct Step {float dt,alpha; int row,mode;};
inline float liquid(float2 a,Level l){
    float dry=(289+a.x)*l.pi,qt=.009f+.001f*a.y,t=dry;
    for(int j=0;j<4;j++){
        float e=611.2f*exp(17.67f*(t-273.15f)/(t-29.65f));
        float sat=.622f*(1-qt)*e/(l.p-e);
        if(!j && qt<=sat)return 0.f;
        float slope=sat*4302.65f/((t-29.65f)*(t-29.65f))*l.p/(l.p-e);
        t-=(t-dry-2433.5f*(qt-sat))/(1+2433.5f*slope);
    }
    return max(0.f,(t-dry)/2433.5f);
}
kernel void initState(device float4 *m,device float2 *a,constant Step &s,uint i [[thread_position_in_grid]]){
    float z=i/H*dz+2.5f;
    // Prolong the exact 96-grid random field, retaining each cell average.
    uint ratio=N/96;
    uint r=(i/H)*9216+((i/N)%N/ratio)*96+i%N/ratio+1;
    r^=r>>16;r*=0x7feb352du;r^=r>>15;r*=0x846ca68bu;r^=r>>16;
    a[i]=z>840?float2(8.5f+pow(z-840,1.f/3),-7.5f):float2(z<200?(float(r)/4294967296.f-.5f)*RF_NOISE:0.f,0);
    m[i]=0;
    if(s.mode==1){
        m[i].x=1;
        a[i]=float2(sin(2*M_PI_F*(i%N)/N),.3f);
    }
}
// Subtract the plane mean to keep hydrostatic buoyancy out of the pressure RHS.
kernel void thermo(device const float2 *a,constant Level *l,device float2 *b,
                   uint k [[threadgroup_position_in_grid]],uint t [[thread_index_in_threadgroup]]){
    threadgroup float sums[128];
    float total=0;
    for(int j=t;j<H;j+=128){
        int i=k*H+j;
        float q=liquid(a[i],l[k]);
        float tv=(289+a[i].x+2433.5f*q/l[k].pi)*(1+.608f*(.009f+.001f*a[i].y)-1.608f*q);
        float force=9.81f*(tv-290.58f)/290.58f;
        b[i]=float2(force,q);
        total+=force;
    }
    sums[t]=total;
    for(int n=64;n;n/=2){
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if(t<uint(n))sums[t]+=sums[t+n];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup|mem_flags::mem_device);
    for(int j=t;j<H;j+=128)b[k*H+j].x-=sums[0]/H;
}
// Cloud radiative flux (W/m²) from optical depth above and below each face.
// Positive flux divergence cools the layer. Return temperature tendency in K/s.
kernel void radiation(device const float2 *b,constant Level *l,device float *heat,
                       device float *path,device const float2 *state,constant int &inversion,uint j [[thread_position_in_grid]]){
    float total=0;
    for(int k=0;k<Z;k++)total+=l[k].rho*b[k*H+j].y*dz;
    path[j]=1000*total;
    // RF01 third flux term (PyCLES RadiationDyCOMS_RF01). The highest
    // cell with qt > 8 g/kg defines the local inversion face. The state
    // stores qt in g/kg relative to 9, so the threshold is -1.
    int cap=-1;
    if(inversion){
        for(int k=Z-1;k>=0;k--){
            if(state[k*H+j].y > -1.f){cap=k;break;}
        }
    }
    float zi=(cap+1)*dz;
    float scale=cap<0?0.f:l[max(cap,0)].rho*1004.f*3.75e-6f;
    float below=0,prev=RF_F0*exp(-85*total)+22;
    for(int k=0;k<Z;k++){
        int i=k*H+j;
        below+=l[k].rho*b[i].y*dz;
        float f=RF_F0*exp(-85*max(total-below,0.f))+22*exp(-85*below);
        if(cap>=0 && k>cap){
            float depth=(k-cap)*dz;
            f+=scale*pow(depth,1.f/3.f)*(zi+.25f*depth);
        }
        heat[i]=(prev-f)/(l[k].rho*1015*l[k].pi*dz);
        prev=f;
    }
}
struct Flux {float4 v;float2 a;};
inline float sampleFace(device const float4 *m,device const float2 *a,constant Level *l,
                        int i,int axis,int offset,int field){
    int h=neighbor(i,axis,offset);
#ifdef HYBRID
    // Passive liquid shares all three transport stages and face fluxes.
    if(field==5)return m[h].w/l[h/H].rho;
#endif
    if(field>=3)return a[h][field-3];
    if(field==2 && axis==2 && (i/H+offset<0||i/H+offset>=Z-1))return 0.f;
    return m[h][field]/(field==2?l[h/H].upper:l[h/H].rho);
}
inline float flux9(device const float4 *m,device const float2 *a,constant Level *l,
                   int i,int axis,int field,float speed){
    int dir=speed>=0?1:-1,start=dir==1?0:1;
    float q[9];
    #pragma unroll
    for(int j=0;j<9;j++)q[j]=sampleFace(m,a,l,i,axis,start+dir*(j-4),field);
    return speed*face9(q[0],q[1],q[2],q[3],q[4],q[5],q[6],q[7],q[8]);
}
// Momentum control volumes are offset half a cell. Average adjacent mass
// fluxes so their divergence vanishes on the staggered grid as well.
kernel void transport(device const float4 *m,device const float2 *a,constant Level *l,
                      device Flux *flux,constant int &axis,uint i [[thread_position_in_grid]]){
    float speed=m[i][axis];
    Flux f;
    f.v=0;
    for(int j=0;j<3;j++){
        float u=.5f*(speed+m[neighbor(i,j,1)][axis]);
        f.v[j]=flux9(m,a,l,i,axis,j,u);
    }
    f.a=float2(flux9(m,a,l,i,axis,3,speed),flux9(m,a,l,i,axis,4,speed));
#ifdef HYBRID
    f.v.w=flux9(m,a,l,i,axis,5,speed);
#endif
    flux[i]=f;
}
kernel void advance(device const float4 *m,device const float2 *a,
                    device const float4 *m0,device const float2 *a0,
                    device const Flux *fx,device const Flux *fy,device const Flux *fz,
                    device const float2 *b,device const float *heat,constant Level *l,
                    device float4 *outM,device float2 *outA,constant Step &s,uint i [[thread_position_in_grid]]){
    int k=i/H,x=neighbor(i,0,-1),y=neighbor(i,1,-1);
    float4 dm=(fx[x].v-fx[i].v+fy[y].v-fy[i].v)/dx+((k?fz[i-H].v:float4(0))-fz[i].v)/dz;
    float2 da=((fx[x].a-fx[i].a+fy[y].a-fy[i].a)/dx+((k?fz[i-H].a:float2(0))-fz[i].a)/dz)/l[k].rho;
    if(!s.mode){
        int above=neighbor(i,2,1);
        dm.z+=.5f*l[k].upper*(b[i].x+b[above].x);
#ifndef HYBRID
        da.x+=heat[i];
        da+=3.75e-6f*(k+.5f)*(a[above]-a[i]);
        if(!k){
            da+=float2(RF_HEAT/(1015*l[k].pi),RF_LATENT/2470)/(dz*l[k].rho);
            float2 wind=float2(7,-5.5f)+m[i].xy/l[k].rho;
            dm.xy-=.0011f*length(wind)*wind*l[k].rho/dz;
        }
#endif
    }
    outM[i]=mix(m[i]+s.dt*dm,m0[i],s.alpha);
    if(k==Z-1)outM[i].z=0;
    outA[i]=mix(a[i]+s.dt*da,a0[i],s.alpha);
}
kernel void diagnostics(device const float4 *m,device const float2 *a,constant Level *l,
                        device const float2 *b,device float2 *slice,device float4 *stats,
                        constant Step &s,uint i [[thread_position_in_grid]],uint t [[thread_index_in_simdgroup]]){
    int k=i/H;
    float3 v=m[i].xyz/float3(l[k].rho,l[k].rho,l[k].upper);
    if(i/N%N==s.row){
        // Match the old section at y=1697.5 m, between fine rows 96 and 97.
        float2 section=float2(v.z,b[i].y*1000);
        if(N==192)section=.5f*(section+float2(m[i+N].z/l[k].upper,b[i+N].y*1000));
        slice[k*N+i%N]=section;
    }
    float rate=dot(abs(v),float3(1/dx,1/dx,1/dz));
    float4 d=float4(rate,abs(divM(m,i)),abs(v.z),all(isfinite(v))&&all(isfinite(a[i]))?0.f:1.f);
    d=simd_max(d);
    if(!t)stats[i/32]=d;
}
