#pragma once
#import <Cocoa/Cocoa.h>
#include <functional>
#include <atomic>
enum DiskField { Liquid = 1, U = 2, VWind = 4, W = 8, ThetaL = 16, Qt = 32, Ql = 64 };
constexpr int Velocity = U | VWind | W;
struct RunConfig {
    int width = 192, minutes = 120;
    float dt = 4, cfl = .55f, amplitude = .05f, sensible = 15, latent = 115, top = 70;
    bool inversion = false, bomex = false;
    NSString *directory = nil, *restart = nil;
    int resume = 0, first = 0, interval = 30, checkpoint = 300, fields = Liquid;
    bool disk = false;
#ifdef RF01_VDB
    bool sparse = true;
#else
    bool sparse = false;
#endif

    double dx() const; // Metres.
    int end() const;   // Seconds.
    // Times that save a field or a checkpoint, and the next one after t.
    bool due(int t, int period) const;
    bool saveState(int t) const;
    int next(int t) const;
};
// A callback may publish a plot, a volume, or both. A volume is either
// compressed NSData (memory mode) or a path to a complete .lwc or .vdb file.
using FrameSink = std::function<bool(NSData *, int, id)>;
using Progress = std::function<void(float)>;
void live(RunConfig, FrameSink, Progress, std::atomic<bool> *);
