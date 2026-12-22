// One face shared by both adjacent control volumes. m = mass flux,
// a = (theta_l, total water) perturbations, b = (buoyancy, liquid).
inline Flux minuteFace(device const float4 *m, device const float2 *a, constant Level *l,
                       device const float2 *b, int i, int axis, int enhanced) {
    int j = neighbor(i, axis, 1);
    float speed = m[i][axis];
    float3 v;
    for(int f=0; f<3; ++f) {
        float u = .5f*(speed + m[neighbor(i,f,1)][axis]);
        v[f] = upwindFlux9(m,a,l,i,axis,f,u);
    }
    float2 q = float2(upwindFlux9(m,a,l,i,axis,THETA_L,speed),
                      upwindFlux9(m,a,l,i,axis,TOTAL_WATER,speed));
    if(enhanced) {
        // 0.5 m²/s at cloud-clear faces, fading out in liquid-rich interiors.
        float lo=min(b[i].y,b[j].y), hi=max(b[i].y,b[j].y);
        float gate=smoothstep(0.f,.00001f,hi)*(1-smoothstep(.00001f,.0001f,lo));
        float rho=axis==2 ? l[i/H].upper : l[i/H].rho;
        q -= .5f*rho*gate*(a[j]-a[i])/dx;
    }
    Flux result;
    result.v=v;
    result.a=q;
    return result;
}
// Pressure scratch doubles as RHS storage until the stage update completes.
kernel void tendency(device const float4 *m,device const float2 *a,constant Level *l,
                     device const float2 *b,device float *rx,device float *ry,device float *rz,
                     device float2 *ra,constant int &enhanced,uint i [[thread_position_in_grid]]) {
    int k=i/H;
    float3 dm=0;
    float2 da=0;
    for(int axis=0;axis<3;axis++) {
        for(int side=0; side<2; ++side) {
            if(axis==2 && ((side && k==0) || (!side && k==Z-1))) continue;
            int face=side ? neighbor(i,axis,-1) : int(i);
            Flux f=minuteFace(m,a,l,b,face,axis,enhanced);
            float scale=(side ? 1.f : -1.f)/dx;
            dm+=scale*float3(f.v);
            da+=scale*float2(f.a);
        }
    }
    rx[i]=dm.x;
    ry[i]=dm.y;
    rz[i]=dm.z+.5f*l[k].upper*(b[i].x+b[neighbor(i,2,1)].x);
    ra[i]=da/l[k].rho;
}
kernel void evolve(device const float4 *m0,device const float2 *a0,device float4 *m,device float2 *a,
                   device const float *rx,device const float *ry,device const float *rz,
                   device const float2 *ra,constant Step &s,uint i [[thread_position_in_grid]]) {
    float4 v=s.alpha==0 ? m0[i] : m[i];
    float2 q=s.alpha==0 ? a0[i] : a[i];
    m[i]=mix(v+s.dt*float4(rx[i],ry[i],rz[i],0),m0[i],s.alpha);
    if(i/H==Z-1) m[i].z=0;
    a[i]=mix(q+s.dt*ra[i],a0[i],s.alpha);
}
// Full-domain liquid mass per column and maximum Courant rate.
kernel void columns(device const float4 *m,device const float2 *b,constant Level *l,
                    device float4 *out,device float4 *section,uint j [[thread_position_in_grid]]) {
    float4 d=0;
    for(int k=0;k<Z;k++){
        int i=k*H+j;
        float3 v=m[i].xyz/float3(l[k].rho,l[k].rho,l[k].upper);
        float q=b[i].y*l[k].rho*1000;
        d.x+=q*dz;
        d.y=max(d.y,dot(abs(v),float3(1/dx)));
        d.z=max(d.z,abs(divM(m,i)));
        d.w=max(d.w,abs(v.z));
        if(j/N==173) section[k*N+j%N]=float4(v.x,v.z,q,b[i].x);
    }
    out[j]=d;
}
kernel void fogTexture(texture3d<float,access::write> tex [[texture(0)]],
                       device const float2 *b,constant Level *l,uint t [[thread_position_in_grid]]) {
    uint3 p=uint3(t%352,t/352%240,t/(352*240));
    int k=p.y+15;
    int i=k*H+(303-p.z)*N+p.x+16;
    tex.write(float4(b[i].y*l[k].rho*1000),p);
}
