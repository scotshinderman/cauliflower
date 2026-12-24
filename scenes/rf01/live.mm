#include "Recording.hpp"
#include "integrate.hpp"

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
