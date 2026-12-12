#pragma once
#include <algorithm>
#include <cmath>
// Periodic gradient noise on a lattice; coordinates span the unit terrain tile.
inline float terrain(float x,float y,unsigned seed) {
    float sum=0,weight=1,total=0;
    for(int octave=0;octave<4;++octave) {
        int period=5<<octave;
        float X=x*period,Y=y*period;
        int ix=int(X),iy=int(Y);float u=X-ix,v=Y-iy;
        auto fade=[](float t){return t*t*t*(t*(t*6-15)+10);};
        auto dot=[&](int a,int b) {
            unsigned h=seed+0x9e3779b9u*((ix+a)%period)+0x85ebca6bu*((iy+b)%period);
            h^=h>>16; h*=0x7feb352du; h^=h>>15;
            double angle=(h%65536)*(2*M_PI/65536);
            return float(std::cos(angle)*(u-a)+std::sin(angle)*(v-b));
        };
        auto blend=[](float a,float b,float t){return a+(b-a)*t;};
        sum+=weight*blend(blend(dot(0,0),dot(1,0),fade(u)),blend(dot(0,1),dot(1,1),fade(u)),fade(v));
        total+=weight;weight*=.75f;
    }
    return std::clamp(.5f+sum/total,0.f,1.f);
}
