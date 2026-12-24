#pragma once
#include "sim.hpp"
#include "snapshot.hpp"
#include <functional>
#include <chrono>
#include <memory>
inline void snapshot(Sim &s, float time, int row, Snapshot &f) {
    *(Step *)s.params[0].contents = {0, 0, row, 0};
    s.begin();
    s.diagnose(s.a);
    if (s.bomex) s.run(@"radiation", s.H, {s.b, s.levels, s.heat, s.path, s.a});
    s.run(@"diagnostics", s.V, {s.m, s.a, s.levels, s.b, s.slice, s.stats, s.params[0]});
    s.finish();
    s.check();
    f.t = time;
    f.peak = s.w;
    f.row = row;
    memcpy(f.path.data(), s.path.contents, f.path.size() * sizeof(float));
    memcpy(f.section.data(), s.slice.contents, f.section.size() * sizeof(float));
    double sum = 0, sq = 0;
    for (float x : f.path) {
        sum += x;
        sq += x * x;
    }
    const double cells = s.H;
    f.mean = sum / cells;
    f.sd = sqrt(fmax(0, sq / cells - sum * sum / (cells * cells)));
}
// Both the CLI and live app use this clock. Hit each 30 s boundary exactly
// so that comparisons use model time even when adaptive timesteps diverge.
inline void integrate(Sim &s, int end, std::function<bool(const Snapshot &)> receive, float dtMax = 4.f,
               float cfl = .55f, std::function<bool(float)> progress = {}, int start = 0,
               bool restored = false, std::function<int(int)> nextEvent = {}) {
    if (!restored)
        s.init(0);
    Snapshot f(s.N);
    float t = start;
    int next = start;
    while (true) {
        @autoreleasepool {
            if (t >= next) {
                snapshot(s, t, s.N / 2, f);
                if (!receive(f) || t >= end)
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
