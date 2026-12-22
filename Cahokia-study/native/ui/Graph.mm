#include "Graph.hpp"
#include <stdexcept>
namespace graph {
static NSArray *links() {
    NSMutableArray *edges = [NSMutableArray array];
    for (int i = first; i < merge; i++) {
        [edges addObject:@[ @(source), @(i), @"FloatVDB" ]];
        [edges addObject:@[ @(i), @(merge), @"Density" ]];
    }
    [edges addObject:@[ @(merge), @(deform), @"Density" ]];
    [edges addObject:@[ @(deform), @(output), @"Density" ]];
    return edges;
}
NSData *encode(const Recipe &r) {
    validate(r);
    NSMutableArray *pieces = [NSMutableArray array];
    for (auto &p : r.parts) {
        NSMutableDictionary *item =
            [@{@"id" : @(p.name.c_str()),
               @"enabled" : @(p.enabled)} mutableCopy];
        for (size_t i = 0; i < fields.size(); i++)
            item[keys()[i]] = @(p.*fields[i]);
        [pieces addObject:item];
    }
    NSDictionary *graph = @{
        @"version" : @1,
        @"edges" : links(),
        @"pieces" : pieces,
        @"mask" : @(r.mask),
        @"motion" : @(r.motion),
        @"frame" : @(r.frame)
    };
    return
        [NSJSONSerialization dataWithJSONObject:graph
                                        options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                          error:nil];
}
static double number(id n) {
    if (![n isKindOfClass:NSNumber.class])
        throw std::runtime_error("Missing numeric graph parameter");
    return [n doubleValue];
}
Recipe decode(NSData *data, const Recipe &defaults) {
    NSDictionary *d =
        data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![d isKindOfClass:NSDictionary.class] || ![d[@"version"] isEqual:@1] ||
        ![links() isEqual:d[@"edges"]] || ![d[@"pieces"] isKindOfClass:NSArray.class] ||
        [d[@"pieces"] count] != defaults.parts.size())
        throw std::runtime_error("Expected a Cahokia v1 assembly graph");
    Recipe r = defaults;
    r.mask = number(d[@"mask"]);
    r.motion = number(d[@"motion"]) != 0;
    double frame = number(d[@"frame"]);
    if (!(frame >= 0 && frame <= 144 && floor(frame) == frame))
        throw std::runtime_error("Invalid frame");
    r.frame = int(frame);
    for (size_t i = 0; i < r.parts.size(); i++) {
        NSDictionary *item = d[@"pieces"][i];
        auto &p = r.parts[i];
        if (![item isKindOfClass:NSDictionary.class] || ![item[@"id"] isEqual:@(p.name.c_str())])
            throw std::runtime_error("Unexpected assembly piece");
        p.enabled = number(item[@"enabled"]) != 0;
        for (size_t j = 0; j < fields.size(); j++)
            p.*fields[j] = number(item[keys()[j]]);
    }
    validate(r);
    return r;
}
} // namespace graph
