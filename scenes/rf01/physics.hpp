#pragma once
#import <Metal/Metal.h>
#include <stdexcept>

// Grid and case, fixed when a kernel's pipeline is built. The order matches the
// function constants in pressure.metal.
struct Physics {
    int width; // Horizontal cells, 96, 192 or 384. There are always 300 levels.
    float dx, dz;
    bool bomex;
    float wind;                        // Fraction of the standard BOMEX wind.
    float sensible, latent, noise, top; // RF01 fluxes in W/m². Noise in K, full range.
    bool swelling;                     // The projection takes a target divergence.

    Physics(int width, float dx, float dz)
        : width(width), dx(dx), dz(dz), bomex(false), wind(1), sensible(15), latent(115), noise(.1f),
          top(70), swelling(false) {
        if (width != 96 && width != 192 && width != 384)
            throw std::runtime_error("The grid must be 96, 192 or 384 cells wide");
    }
    static Physics rf01(int width) { return {width, 3360.f / width, 5}; }
    // The calm variant halves the domain and weakens the wind.
    static Physics tradeWind(int width, bool calm = false) {
        Physics p(width, (calm ? 3200.f : 6400.f) / width, 10);
        p.bomex = true;
        p.wind = calm ? .16f : 1;
        return p;
    }
    MTLFunctionConstantValues *constants() const {
        auto values = [MTLFunctionConstantValues new];
        [values setConstantValue:&width type:MTLDataTypeInt atIndex:10];
        [values setConstantValue:&bomex type:MTLDataTypeBool atIndex:11];
        [values setConstantValue:&swelling type:MTLDataTypeBool atIndex:12];
        int index = 13;
        for (const float *value : {&dx, &dz, &wind, &sensible, &latent, &noise, &top})
            [values setConstantValue:value type:MTLDataTypeFloat atIndex:index++];
        return values;
    }
};
