#include "Recording.hpp"
#include "integrate.hpp"
#include <algorithm>
#include <atomic>

double RunConfig::dx() const { return (bomex ? 6400. : 3360.) / width; }
int RunConfig::end() const { return minutes * 60; }
bool RunConfig::due(int t, int period) const { return period > 0 && t >= first && (t - first) % period == 0; }
bool RunConfig::saveState(int t) const { return checkpoint > 0 && t >= first && (due(t, checkpoint) || t == end()); }
int RunConfig::next(int t) const {
    int target = std::min(end(), t - t % 30 + 30);
    if (disk)
        for (int p : {fields ? interval : 0, checkpoint})
            if (p > 0)
                target = std::min(target, t < first ? first : t + p - (t - first) % p);
    return target;
}

void live(RunConfig c, FrameSink receive, Progress progress, std::atomic<bool> *stop) {
    auto physics = c.bomex ? Physics::tradeWind(c.width) : Physics::rf01(c.width);
    physics.sensible = c.sensible;
    physics.latent = c.latent;
    physics.noise = 2 * c.amplitude;
    physics.top = c.top;
    Sim sim(physics);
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
            NSData *data = nil;
            if (plot) {
                auto bytes = f.bytes();
                data = [NSData dataWithBytes:bytes.data() length:bytes.size()];
            }
            return (!data && !volume) || receive(data, t, volume);
        },
        c.dt, c.cfl,
        [&](float t) {
            progress(t);
            return !stop->load();
        },
        c.resume, c.restart != nil, [&](int t) { return c.next(t); });
}
