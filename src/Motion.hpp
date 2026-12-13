#pragma once
#include <algorithm>
#include <cmath>
#include <simd/simd.h>
#include <vector>

namespace growth {
using F4=simd_float4;
using F3=simd_float3;
struct Transform { F4 rest, current, rotation; };
inline float ease(float t,float a,float b) {
    float x=std::clamp((t-a)/(b-a),0.f,1.f);
    return x*x*(3-2*x);
}
inline F3 rotate(F3 v,float a) {
    // Roll in the camera-facing plane around the viewing azimuth.
    F3 right={.92434f,0,-.38156f},up={0,1,0};
    float x=simd_dot(v,right),c=std::cos(a)-1,s=std::sin(a);
    return v+right*(x*c-v.y*s)+up*(x*s+v.y*c);
}
// Low frequency displacement shared by nearby rest positions, like Mountain.
// Subtract frame zero so enabling motion leaves the original shape intact.
inline F3 mountain(F3 p,float t) {
    F3 d={};
    for(int j=0;j<6;j++) {
        float a=2.4f*j;
        F3 axis={std::sin(a),.6f*std::cos(a*2),std::cos(a)};
        F3 dir={std::cos(a),.55f*std::sin(1.3f*a),-std::sin(a)};
        float phase=simd_dot(p,axis)*(.37f+.13f*(j%3))+a;
        d+=dir*((std::sin(phase+t*(1.6f+.28f*j))-std::sin(phase))*.17f);
    }
    return d;
}
inline std::vector<Transform> pose(const std::vector<F4>& base,const std::vector<unsigned>& root,float t,bool branch=false) {
    std::vector<Transform> pose;
    const float rise=t*(1.24f-.24f*t);
    for(size_t i=0;i<base.size();++i) {
        unsigned id=root[i];
        F4 p=base[i],anchor=base[id];
        F3 move={};
        float scale=1,angle=0;
        if(id>=33 && id<38) {
            float h=ease(anchor.y,1.7f,11.f);
            move=F3{-.44f*h,4.6f*h,.6f*h}*rise;
            scale+=.17f*rise*h;
            angle=.24f*rise*h;
            if(branch && id!=37) {
                // Roots 34-36 surge in sequence. The left and right clusters
                // change radius, elevation and tilt on different schedules.
                F3 right={.92434f,0,-.38156f},front={.38156f,0,.92434f};
                float a=ease(t,.01f,.51f),b=ease(t,.18f,.80f),c=ease(t,.34f,.94f);
                if(id==34) {
                    move+=a*(right*1.28f+front*.75f)+F3{0,.95f*a-.42f*c,0};
                    scale+=.27f*a-.12f*c; angle-=.51f*a;
                } else if(id==35) {
                    move+=b*(-1.66f*right+1.26f*front)+F3{0,.7f*a-1.3f*c,0};
                    scale+=.25f*b; angle+=.48f*b;
                } else if(id==36) {
                    move+=c*(right*1.03f-front*.42f)+F3{0,.45f*b-.24f*c,0};
                    scale+=.13f*c; angle-=.29f*c;
                }
            }

        } else if(id>=38) {
            float stall=ease(t,-.12f,id<42?.36f:.49f);
            float h=ease(anchor.y,2.f,6.5f);
            stall-=ease(0,-.12f,id<42?.36f:.49f);
            move.y=h*(stall*1.08f-.18f*ease(t,.63f,1.f));
            scale+=.075f*stall*h;
            angle=(id<42?.12f:-.12f)*stall*h;
        }
        float moving=id<33?0.f:(id<38?t:std::min(t,.45f));
        move+=mountain(p.xyz,moving)*ease(p.y,2,8);
        F3 c=anchor.xyz+move+rotate(p.xyz-anchor.xyz,angle)*scale;
        pose.push_back({p,simd_make_float4(c,p.w*scale),F4{std::cos(angle),std::sin(angle),1,0}});
    }
    // Each bud begins completely within its parent. Local normal sweeps
    // from upward to outward; daughters follow the parent's moving center.
    auto bud=[&](unsigned parent,float side,float front,float start,float end,
                 float radius,float reach,float turn) {
        Transform a=pose.at(parent);
        float u=ease(t,start,end),v=ease(t,start+.12f,end+.1f);
        F3 right={.92434f,0,-.38156f},toward={.38156f,0,.92434f};
        F3 normal=simd_normalize(F3{0,1,0}+side*right+front*toward);
        F3 outward=rotate(normal,turn*v);
        float r=radius*(.21f+.79f*u);
        F3 c=a.current.xyz+outward*a.current.w*(.39f+(reach-.39f)*u);
        F3 rest=a.rest.xyz+normal*a.rest.w*.39f;
        float roll=turn*v+std::atan2(a.rotation.y,a.rotation.x);
        // A partial radius correction avoids inflating fine detail by 5x.
        pose.push_back({simd_make_float4(rest,radius*.21f),simd_make_float4(c,r),
            F4{std::cos(roll),std::sin(roll),u,0}});
        return unsigned(pose.size()-1);
    };
    auto left=bud(37,-1.12f,.55f,.02f,.68f,2.35f,1.22f,.66f);
    auto right=bud(36,1.55f,.16f,.1f,.78f,2.22f,1.30f,-.34f);
    auto crest=bud(37,.22f,.22f,.26f,1.1f,2.24f,1.27f,-.26f);
    auto front=bud(37,-.14f,2.4f,.14f,.75f,2.06f,1.31f,.32f);
    bud(front,-1.4f,.74f,.43f,.93f,1.16f,1.22f,.3f);
    bud(front,1.4f,.7f,.49f,1.f,1.f,1.15f,-.38f);
    bud(35,-1.7f,.66f,.22f,.85f,1.88f,1.36f,.22f);
    bud(35,1.45f,1.f,.29f,.97f,1.64f,1.29f,-.41f);
    bud(36,-.72f,2.2f,.16f,.71f,1.63f,1.19f,.43f);
    bud(left,-.96f,.23f,.35f,.88f,1.26f,1.25f,.52f);
    bud(left,.38f,.54f,.48f,1,1.33f,1.21f,-.28f);
    bud(right,-.24f,.52f,.5f,1.f,1.4f,1.32f,.16f);
    bud(right,1.16f,.25f,.55f,1,1.15f,1.31f,-.33f);
    bud(crest,-.62f,.47f,.61f,1,1.21f,1.19f,.21f);
    bud(crest,1.5f,.53f,.45f,.92f,1.24f,1.19f,-.57f);
    if(branch) {
        // Feeders emerge from lower, moving parents before the crown tops out.
        auto low=bud(34,1.65f,1.5f,.03f,.61f,2.36f,1.1f,-.38f);
        auto mid=bud(35,-1.24f,1.8f,.11f,.68f,2.68f,1.15f,.52f);
        auto shoulder=bud(35,1.23f,1.32f,.42f,1.05f,2.18f,1.23f,-.25f);
        bud(low,-.6f,1.36f,.34f,.86f,1.52f,1.22f,.26f);
        bud(low,1.6f,.3f,.27f,.77f,1.33f,1.16f,-.37f);
        bud(mid,-1.28f,.85f,.44f,.93f,1.48f,1.11f,.32f);
        bud(mid,.64f,1.1f,.52f,1,1.48f,1.22f,-.24f);
        bud(shoulder,1.24f,.55f,.60f,1,1.34f,1.18f,-.41f);
    }
    return pose;
}
}
