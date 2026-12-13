#include "live.hpp"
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
NSString *literal(float v) {
    return [NSString stringWithFormat:@"%.9ef", v];
}
} // namespace
#if RF_N == 96
#define LIVE_ENTRY live96
#else
#define LIVE_ENTRY live192
#endif
void LIVE_ENTRY(RunConfig c, FrameSink receive, Progress progress, std::atomic<bool> *stop) {
    NSString *path = [NSBundle.mainBundle pathForResource:@"live" ofType:@"metal"];
    MTLCompileOptions *opts = [MTLCompileOptions new];
    opts.preprocessorMacros = @{
        @"RF_N" : @(RF_N),
        @"RF_HEAT" : literal(c.sensible),
        @"RF_LATENT" : literal(c.latent),
        @"RF_NOISE" : literal(2 * c.amplitude),
        @"RF_F0" : literal(c.top)
    };
    Sim sim(path, opts);
    sim.inversion = c.inversion;
    integrate(
        sim, c.minutes * 60,
        [&](const Snapshot &f) { return receive([NSData dataWithBytes:&f length:sizeof f], int(f.t)); }, c.dt,
        c.cfl,
        [&](float t) {
            progress(t);
            return !stop->load();
        });
}
