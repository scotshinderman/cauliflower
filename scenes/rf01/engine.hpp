#pragma once
#import "Compute.hpp"
#include "physics.hpp"
#include <initializer_list>
using Buf = id<MTLBuffer>;
constexpr int Z = 300; // Levels on every grid.
struct Level {
    float rho, upper, pi, p;
};
struct Engine {
    Compute gpu;
    const Physics physics;
    const int N, H, V; // Cells along a side, in a layer and in total.
    MTLFunctionConstantValues *constants;
    NSMutableDictionary *states;
    id<MTLCommandBuffer> cmd;
    id<MTLComputeCommandEncoder> enc;
    Buf levels, m, p, spec, c;
    const bool bomex;

    explicit Engine(Physics physics);
    // Shared float32 storage. Without a count it holds one value per cell.
    Buf buf();
    Buf buf(int count);
    void initializeLevels();
    // Every run() between begin() and finish() shares one command buffer.
    void begin();
    void finish();
    void run(NSString *name, int n, std::initializer_list<Buf> args, int param = 0, int width = 128);
    // Removes the divergence of a mass flux.
    void project(Buf flux);
    // Projects a known field. Throws if the result is wrong.
    void test();
};
