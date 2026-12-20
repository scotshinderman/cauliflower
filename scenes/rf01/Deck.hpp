#pragma once
#import <AppKit/AppKit.h>
#include <functional>
#include <memory>

struct DeckSettings {
    int width = 896, samples = 128, bounces = 64;
    float down = 39, heading = 0, span = 2650, sunAz = -100.954f, sunAlt = 11.342f;
    float ev = 0, radius = 10, asymmetry = .85f;
    bool filter = true, bomex = false;
    bool compact = false;
    float eyeX = 3200, eyeY = 500, eyeZ = 240;
    // Negative tilt looks up. Perspective span is measured at 3 km range.
    void tradeWindView() {
        bomex = true;
        down = -12; heading = 0; span = 3600;
        sunAz = -118; sunAlt = 32;
    }
};
struct DeckGPU;
class DeckRenderer {
    std::unique_ptr<DeckGPU> impl;

  public:
    explicit DeckRenderer(NSString *source);
    ~DeckRenderer();
    // Uncompressed, x-fastest float32 liquid mass density in kg/m³.
    NSBitmapImageRep *render(NSData *volume, int n, DeckSettings opts, std::function<bool()> cancelled = {},
                             std::function<void(NSBitmapImageRep *, int)> preview = {});
};
