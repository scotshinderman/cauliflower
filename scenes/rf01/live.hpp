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
    double dx() const { return (bomex ? 6400. : 3360.) / width; }
    NSString *directory = nil, *restart = nil;
    int resume = 0, first = 0, interval = 30, checkpoint = 300, fields = Liquid;
    bool disk = false;
#ifdef RF01_VDB
    bool sparse = true;
#else
    bool sparse = false;
#endif
    int end() const { return minutes * 60; }
    bool due(int t, int period) const { return period > 0 && t >= first && (t - first) % period == 0; }
    bool saveState(int t) const { return checkpoint > 0 && t >= first && (due(t, checkpoint) || t == end()); }
    int next(int t) const {
        int target = std::min(end(), t - t % 30 + 30);
        if (disk)
            for (int p : {fields ? interval : 0, checkpoint})
                if (p > 0)
                    target = std::min(target, t < first ? first : t + p - (t - first) % p);
        return target;
    }
};
// A callback may publish a plot, a volume, or both. A volume is either
// compressed NSData (memory mode) or a path to a complete .lwc or .vdb file.
using FrameSink = std::function<bool(NSData *, int, id)>;
using Progress = std::function<void(float)>;
void live96(RunConfig, FrameSink, Progress, std::atomic<bool> *);
void live192(RunConfig, FrameSink, Progress, std::atomic<bool> *);
