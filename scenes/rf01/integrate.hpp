#include "sim.hpp"
#include "snapshot.hpp"
#include <functional>
#include <chrono>
#include <memory>
void snapshot(Sim &s, float time, int row, Snapshot &f) {
    *(Step *)s.params[0].contents = {0, 0, row, 0};
    s.begin();
    s.diagnose(s.a);
    if (s.bomex) s.run(@"radiation", H, {s.b, s.levels, s.heat, s.path, s.a});
    s.run(@"diagnostics", V, {s.m, s.a, s.levels, s.b, s.slice, s.stats, s.params[0]});
    s.finish();
    s.check();
    f.t = time;
    f.peak = s.w;
    f.row = row;
    memcpy(f.path, s.path.contents, sizeof f.path);
    memcpy(f.section, s.slice.contents, sizeof f.section);
    double sum = 0, sq = 0;
    for (float x : f.path) {
        sum += x;
        sq += x * x;
    }
    f.mean = sum / H;
    f.sd = sqrt(fmax(0, sq / H - sum * sum / (H * H)));
}
// Both the CLI and live app use this clock. Hit each 30 s boundary exactly
// so that comparisons use model time even when adaptive timesteps diverge.
void integrate(Sim &s, int end, std::function<bool(const Snapshot &)> receive, float dtMax = 4.f,
               float cfl = .55f, std::function<bool(float)> progress = {}, int start = 0,
               bool restored = false, std::function<int(int)> nextEvent = {}) {
    if (!restored)
        s.init(0);
    // Fine snapshots exceed the default GCD worker stack size.
    auto f = std::make_unique<Snapshot>();
    float t = start;
    int next = start;
    while (true) {
        @autoreleasepool {
            if (t >= next) {
                snapshot(s, t, N / 2, *f);
                if (!receive(*f) || t >= end)
                    return;
                next = nextEvent ? nextEvent(next) : std::min(end, next + 30);
            }
            float dt = std::min({dtMax, cfl / std::max(.001f, s.rate), next - t});
            if (dt < .01f && next - t > .01f)
                throw std::runtime_error("unstable step");
            s.step(dt);
            s.check();
            t += dt;
            if (progress && !progress(t))
                return;
        }
    }
}
