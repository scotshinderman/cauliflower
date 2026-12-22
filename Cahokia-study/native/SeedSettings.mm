#import "SeedSettings.hpp"
#include <cmath>

const SeedFieldSpec seedFields[SeedFieldCount] = {
    {"seed", "Shape seed", "1", 0, 1000000, true},
    {"length", "Length", "2", .2, 8, false},
    {"width", "Width", "0.25", .1, 2, false},
    {"distortion", "Distortion", "1", 0, 3, false},
    {"offset", "Offset", "30", 0, 1000000, true},
    {"lift", "Lift", "1", 0, 2, false},
    {"minRadius", "Min radius", "1", .1, 4, false},
    {"maxRadius", "Max radius", "2", .1, 4, false},
    {"generations", "Generations", "3", 1, 6, true},
    {"elementSize", "Element size", "7", .01, 1000, false},
    {"amplitude", "Amplitude", "3", 0, 100, false},
    {"roughness", "Roughness", "0.4", 0, 1, false},
    {"lacunarity", "Lacunarity", "2.01234", 1.8, 3, false},
    {"octaves", "Octaves", "8", 0, 12, true},
    {"raw", "Raw (0/1)", "0", 0, 1, true,
     "0 remaps noise using its distribution. 1 uses the raw noise."},
    {"noiseSeed", "Noise seed", "-1", -1, 4294967295., true,
     "−1 follows the main seed. Use 0 to 4294967295 for Mountain only."},
};

static constexpr int settingsVersion = 1;
static NSString *group(NSUInteger field) { return field < ShapeFieldCount ? @"shape" : @"mountain"; }
static BOOL isNumber(id value) { return [value isKindOfClass:NSNumber.class]; }

@implementation SeedSettings
- (instancetype)initWithSeed:(uint32_t)seed values:(NSArray<NSString *> *)values {
    if ((self = [super init])) {
        _seed = seed;
        _values = [values copy];
    }
    return self;
}
+ (instancetype)standard:(uint32_t)seed {
    NSMutableArray *values = [NSMutableArray array];
    for (const auto &field : seedFields)
        [values addObject:@(field.standard)];
    return [[self alloc] initWithSeed:seed values:values];
}
+ (BOOL)accepts:(double)number field:(NSUInteger)field {
    const auto &f = seedFields[field];
    return number >= f.low && number <= f.high && (!f.whole || std::floor(number) == number);
}
+ (instancetype)seed:(uint32_t)seed numbers:(NSArray<NSNumber *> *)numbers {
    if (numbers.count != SeedFieldCount ||
        numbers[MaxRadius].doubleValue < numbers[MinRadius].doubleValue)
        return nil;
    NSMutableArray *values = [NSMutableArray array];
    for (NSUInteger i = 0; i < SeedFieldCount; ++i) {
        double n = numbers[i].doubleValue;
        if (![self accepts:n field:i])
            return nil;
        // Shortest text that round-trips the float used by the generator.
        [values addObject:seedFields[i].whole ? @((long long)n).stringValue
                                              : @((float)n).stringValue];
    }
    return [[self alloc] initWithSeed:seed values:values];
}
+ (instancetype)load:(NSString *)path {
    NSData *data = [NSData dataWithContentsOfFile:path];
    NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil]
                              : nil;
    if (![json isKindOfClass:NSDictionary.class] || !isNumber(json[@"version"]) ||
        [json[@"version"] intValue] != settingsVersion || !isNumber(json[@"seed"]))
        return nil;
    double seed = [json[@"seed"] doubleValue];
    if (!(seed >= 0 && seed <= UINT32_MAX) || std::floor(seed) != seed)
        return nil;
    NSMutableArray *numbers = [NSMutableArray array];
    for (NSUInteger i = 0; i < SeedFieldCount; ++i) {
        NSDictionary *fields = json[group(i)];
        id value = [fields isKindOfClass:NSDictionary.class] ? fields[@(seedFields[i].name)] : nil;
        if (!isNumber(value))
            return nil;
        [numbers addObject:value];
    }
    return [self seed:uint32_t(seed) numbers:numbers];
}
- (BOOL)save:(NSString *)path error:(NSError **)error {
    NSDictionary *groups = @{
        @"shape" : [NSMutableDictionary dictionary],
        @"mountain" : [NSMutableDictionary dictionary]
    };
    // Decimal numbers keep 0.4 readable instead of exposing its binary value.
    for (NSUInteger i = 0; i < SeedFieldCount; ++i)
        groups[group(i)][@(seedFields[i].name)] =
            [NSDecimalNumber decimalNumberWithString:_values[i]
                                              locale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
    NSDictionary *json = @{
        @"version" : @(settingsVersion),
        @"seed" : @(_seed),
        @"shape" : groups[@"shape"],
        @"mountain" : groups[@"mountain"]
    };
    NSData *data =
        [NSJSONSerialization dataWithJSONObject:json
                                        options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                          error:error];
    return data && [data writeToFile:path options:NSDataWritingAtomic error:error];
}
- (BOOL)isEqual:(id)other {
    return [other isKindOfClass:SeedSettings.class] && _seed == [other seed] &&
           [_values isEqual:[other values]];
}
- (NSUInteger)hash {
    return _seed ^ _values[Lift].hash ^ _values[Roughness].hash;
}
- (BOOL)standard {
    return [self isEqual:[SeedSettings standard:_seed]];
}
- (NSArray<NSString *> *)shapeArguments {
    return [_values subarrayWithRange:NSMakeRange(0, ShapeFieldCount)];
}
- (NSArray<NSString *> *)mountainArguments {
    return [_values subarrayWithRange:NSMakeRange(ElementSize, NoiseSeed - ElementSize)];
}
- (NSString *)noiseSeed {
    return _values[NoiseSeed].longLongValue < 0 ? nil : _values[NoiseSeed];
}
- (NSString *)shapeFile {
    return [NSString stringWithFormat:@"shape%@.points", _values[Generations]];
}
@end
