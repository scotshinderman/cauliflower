// Positive inside, calibrated in metres. Sphere data are only read here.
// Regions of overlap have bounded moisture and a single virtual temperature.
kernel void seedBank(device float4 *m,device float2 *a,constant Level *l,
    constant float4 *balls,constant uint &mode,uint i [[thread_position_in_grid]]){
    int k=i/H;
    float3 p=(float3(i%N,i/N%N,k)+.5f)*float3(dx,dx,dz);
    float d=-1e5f,weighted=0,weight=0;
    if(mode!=0){
        for(int j=0;j<int(balls[0].x);j++){
            float4 sphere=balls[1+j];
            float r=distance(p,sphere.xyz);
            d=max(d,sphere.w-r);
            float u=max(0.f,1-r*r/(sphere.w*sphere.w));
            weight+=u*u;
            weighted+=u*u*(j==0?1.f:j==1?.62f:0.f);
        }
    }
    float mask=smoothstep(-22.f,22.f,d)*smoothstep(200.f,248.f,p.z);
    float ql=mask*(.00018f+.00062f*smoothstep(210.f,830.f,p.z));
    float core=weighted/max(1.f,weight);
    float cap=smoothstep(1260.f,1320.f,p.z);
    float thetaV=290.58f+.0007f*p.z+5.f*cap+.75f*core;
    float humidity=mix(.86f-.5f*cap,1.f,smoothstep(-95.f,-22.f,d)*smoothstep(155.f,200.f,p.z));
    // Invert the saturation relation including liquid loading. Compressible
    // reference pressure is fixed at each height, as in the RF01 solver.
    float theta=thetaV,qt=0;
    for(int j=0;j<7;j++){
        float t=theta*l[k].pi;
        float e=611.2f*exp(17.67f*(t-273.15f)/(t-29.65f));
        float r=humidity*.622f*e/(l[k].p-e);
        qt=(r+ql)/(1+r);
        theta=thetaV/(1+.608f*qt-1.608f*ql);
    }
    a[i]=float2(theta-2433.5f*ql/l[k].pi-289,(qt-.009f)*1000);
    // A narrow rising core with compensating broad descent. Projection
    // removes the residual plane mean and creates the horizontal response.
    float2 h=(p.xy-balls[1].xy)/155.f;
    float r2=dot(h,h);
    float v=3.4f*(exp(-.5f*r2)-exp(-.5f*r2/16)/16.f);
    float z=(k+1)*dz;
    v*=smoothstep(100.f,400.f,z)*(1-smoothstep(700.f,1030.f,z));
    m[i]=float4(0,0,mode==2?v*l[k].upper:0,ql*l[k].rho);
}
