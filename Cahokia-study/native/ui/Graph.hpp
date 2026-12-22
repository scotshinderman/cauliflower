#pragma once
#include "Cloud.hpp"
#import <Cocoa/Cocoa.h>

// Fixed topology for the study. Port types distinguish the sparse input,
// merged density and final image. Only the recipe and bypass states are edited.
namespace graph {
using namespace cloud;
enum Node { source = 0, first = 1, merge = 12, deform = 13, output = 14 };
inline bool piece(int n) { return n >= first && n < merge; }
inline NSString *title(int n, const Recipe &r) {
    switch (n) {
    case source:
        return @"Disney VDB";
    case merge:
        return @"Maximum";
    case deform:
        return @"Crown flow";
    case output:
        return @"Render";
    default:
        return [NSString stringWithUTF8String:r.parts.at(n - 1).name.c_str()].capitalizedString;
    }
}
inline const std::array<double Part::*, 14> fields = {
    &Part::x,    &Part::y, &Part::z, &Part::angle, &Part::sx, &Part::sy, &Part::sz,
    &Part::fade, &Part::u, &Part::v, &Part::w,     &Part::rx, &Part::ry, &Part::rz};
inline NSArray *keys() {
    return @[
        @"X", @"Y", @"Z", @"Angle", @"Scale X", @"Scale Y", @"Scale Z", @"Feather", @"Source U",
        @"Source V", @"Source W", @"Radius U", @"Radius V", @"Radius W"
    ];
}
NSData *encode(const Recipe &);
Recipe decode(NSData *, const Recipe &);
} // namespace graph
