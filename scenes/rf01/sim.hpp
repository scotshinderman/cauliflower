#pragma once
#include "engine.hpp"
struct Step {
    float dt, alpha;
    int row, mode;
};
struct Sim : Engine {
    bool inversion;
    Buf a, b, heat, path, slice, stats;
    // Three momentum and two scalar fluxes per face (Metal Flux).
    Buf fx, fy, fz;
    Buf m1, m2, a1, a2;
    Buf means;
    Buf params[3];
    float rate, div, w;

    explicit Sim(Physics physics);
    void init(int mode);
    // Liquid water and radiation for one state.
    void diagnose(Buf q);
    void step(float dt, int mode = 0);
    // Reads the largest rate, divergence and |w|. Throws if the flow is invalid.
    void check();
    // Manufactured advection, energy balance and inversion-height checks.
    void verify();
};
