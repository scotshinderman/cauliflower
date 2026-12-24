#pragma once
#import <Metal/Metal.h>

// Grid and case, fixed when a kernel's pipeline is built. The order matches the
// function constants in pressure.metal.
struct Physics {
    int width; // Horizontal cells, 96, 192 or 384. There are always 300 levels.
    float dx, dz;
    bool bomex;
    float wind;                        // Fraction of the standard BOMEX wind.
    float sensible, latent, noise, top; // RF01 fluxes in W/m². Noise in K, full range.
    bool swelling;                     // The projection takes a target divergence.

    Physics(int width, float dx, float dz);
    static Physics rf01(int width);
    // The calm variant halves the domain and weakens the wind.
    static Physics tradeWind(int width, bool calm = false);
    MTLFunctionConstantValues *constants() const;
};
