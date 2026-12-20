#include "Checkpoint.hpp"
#include "DensityIO.hpp"
#import "Compute.hpp"
#include <cmath>
#include <vector>
#include <algorithm>
#include <chrono>
#include <memory>
// Each target is compiled separately. Internal linkage keeps grid strides and
// the Metal buffer layouts private to this translation unit.
namespace {
#include "integrate.hpp"
#include "Recording.hpp"
NSString *literal(float v) { return [NSString stringWithFormat:@"%.9ef", v]; }
} // namespace
#if RF_N == 96
#define LIVE_ENTRY live96
#else
#define LIVE_ENTRY live192
#endif
void LIVE_ENTRY(RunConfig c, FrameSink receive, Progress progress, std::atomic<bool> *stop) {
    NSString *path = [NSBundle.mainBundle pathForResource:@"live" ofType:@"metal"];
    if ([NSBundle.mainBundle.executablePath.lastPathComponent isEqual:@"rf01_resample"])
        path = [NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"all.metal"];
    MTLCompileOptions *opts = [MTLCompileOptions new];
    opts.preprocessorMacros = @{
        @"RF_N" : @(RF_N),
        @"RF_HEAT" : literal(c.sensible),
        @"RF_LATENT" : literal(c.latent),
        @"RF_NOISE" : literal(2 * c.amplitude),
        @"RF_F0" : literal(c.top)
    };
    if (c.bomex) {
        NSMutableDictionary *macros = [opts.preprocessorMacros mutableCopy];
        macros[@"BOMEX"] = @1;
        opts.preprocessorMacros = macros;
    }
    Sim sim(path, opts, c.bomex);
    sim.inversion = c.inversion;
    if (c.restart)
        restore(sim, c);
    if (c.disk)
        beginRecording(c);
    integrate(
        sim, c.minutes * 60,
        [&](const Snapshot &f) {
            int t = int(f.t);
            id volume = captureLive(sim, c, t);
            bool plot = t == c.resume || t % 30 == 0 || t == c.end();
            NSData *data = plot ? [NSData dataWithBytes:&f length:sizeof f] : nil;
            return (!data && !volume) || receive(data, t, volume);
        },
        c.dt, c.cfl,
        [&](float t) {
            progress(t);
            return !stop->load();
        },
        c.resume, c.restart != nil, [&](int t) { return c.next(t); });
}
