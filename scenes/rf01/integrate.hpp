#pragma once
#include "sim.hpp"
#include "snapshot.hpp"
#include <functional>
void snapshot(Sim &s, float time, int row, Snapshot &f);
// Both the CLI and live app use this clock. Hit each 30 s boundary exactly
// so that comparisons use model time even when adaptive timesteps diverge.
void integrate(Sim &s, int end, std::function<bool(const Snapshot &)> receive, float dtMax = 4.f,
               float cfl = .55f, std::function<bool(float)> progress = {}, int start = 0,
               bool restored = false, std::function<int(int)> nextEvent = {});
