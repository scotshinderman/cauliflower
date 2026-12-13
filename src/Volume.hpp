#pragma once
#include <vector>
struct Volume {
    unsigned n[3];
    float corner[3], spacing[3];
    std::vector<float> density;
};
Volume loadVolume(const char *path);

void render(const Volume &volume,const char *output,int view=0,float crownHeight=0,bool scattering=false);
