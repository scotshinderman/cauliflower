#pragma once
template<int Width> struct Frame {
    float t,mean,sd,peak;
    int row;
    float path[Width*Width],section[300*Width*2];
};
using Snapshot=Frame<RF_N>;
