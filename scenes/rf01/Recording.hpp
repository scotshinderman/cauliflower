#pragma once
#include "Checkpoint.hpp"
#include "sim.hpp"
// Load or save the complete solver state. Both throw on failure.
void restore(Sim &s, const RunConfig &c);
void checkpoint(Sim &s, const RunConfig &c, int t, NSString *path);
void writeData(NSData *data, NSString *path);
// Creates the run's folder and its run.json.
void beginRecording(const RunConfig &c);
// Saves whatever is due at t. Returns the liquid volume for the viewer, or nil.
id captureLive(Sim &s, const RunConfig &c, int t);
