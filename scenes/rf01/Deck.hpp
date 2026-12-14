#pragma once
#import <AppKit/AppKit.h>
#include <functional>
#include <memory>

struct DeckSettings {
    int width = 896, samples = 128, bounces = 64;
    float down = 39, heading = 0, span = 2650, sunAz = -100.954f, sunAlt = 11.342f;
    float ev = 0, radius = 10, asymmetry = .85f;
    bool filter = true, finite = false;
    float centerHeight = 770;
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
