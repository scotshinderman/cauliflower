#include "physics.hpp"
#include <initializer_list>
#include <stdexcept>

Physics::Physics(int width, float dx, float dz)
    : width(width), dx(dx), dz(dz), bomex(false), wind(1), sensible(15), latent(115), noise(.1f),
      top(70), swelling(false) {
    if (width != 96 && width != 192 && width != 384)
        throw std::runtime_error("The grid must be 96, 192 or 384 cells wide");
}

Physics Physics::rf01(int width) { return {width, 3360.f / width, 5}; }

Physics Physics::tradeWind(int width, bool calm) {
    Physics p(width, (calm ? 3200.f : 6400.f) / width, 10);
    p.bomex = true;
    p.wind = calm ? .16f : 1;
    return p;
}

MTLFunctionConstantValues *Physics::constants() const {
    auto values = [MTLFunctionConstantValues new];
    [values setConstantValue:&width type:MTLDataTypeInt atIndex:10];
    [values setConstantValue:&bomex type:MTLDataTypeBool atIndex:11];
    [values setConstantValue:&swelling type:MTLDataTypeBool atIndex:12];
    int index = 13;
    for (const float *value : {&dx, &dz, &wind, &sensible, &latent, &noise, &top})
        [values setConstantValue:value type:MTLDataTypeFloat atIndex:index++];
    return values;
}
