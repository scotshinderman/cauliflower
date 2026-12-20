#ifndef CAHOKIA_LIGHTING_SETTINGS_H
#define CAHOKIA_LIGHTING_SETTINGS_H

#ifdef __METAL_VERSION__
typedef float4 LightingSettingsVector;
#else
#include <simd/simd.h>
typedef simd_float4 LightingSettingsVector;
#endif

struct Settings {
    LightingSettingsVector corner, span, steps, right, up, eye;
};

#endif
