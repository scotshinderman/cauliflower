#pragma once
#import <Cocoa/Cocoa.h>
#include <functional>
#include <atomic>
struct RunConfig {
    int width = 192, minutes = 120;
    float dt = 4, cfl = .55f, amplitude = .05f, sensible = 15, latent = 115, top = 70;
    bool inversion = false;
};
using FrameSink = std::function<bool(NSData *, int, NSData *)>;
using Progress = std::function<void(float)>;
void live96(RunConfig, FrameSink, Progress, std::atomic<bool> *);
void live192(RunConfig, FrameSink, Progress, std::atomic<bool> *);
