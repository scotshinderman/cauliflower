#pragma once
#import <Foundation/Foundation.h>

// Ordered as shape-generate arguments, then mountain arguments and its seed.
enum SeedField : NSUInteger {
    ShapeSeed,
    GuideLength,
    GuideWidth,
    Distortion,
    ScatterOffset,
    Lift,
    MinRadius,
    MaxRadius,
    Generations,
    ElementSize,
    Amplitude,
    Roughness,
    Lacunarity,
    Octaves,
    RawNoise,
    NoiseSeed,
    SeedFieldCount
};
constexpr NSUInteger ShapeFieldCount = ElementSize;

struct SeedFieldSpec {
    const char *name;     // Key in settings.json.
    const char *label;    // Editor label.
    const char *standard; // Text passed to the command line.
    double low, high;
    bool whole;
    const char *hint = nullptr;
};
extern const SeedFieldSpec seedFields[SeedFieldCount];

// Everything that determines a generated cloud. Immutable. Each run folder
// stores it as settings.json, so folder names never carry parameters.
@interface SeedSettings : NSObject
@property(nonatomic, readonly) uint32_t seed;
@property(nonatomic, readonly) NSArray<NSString *> *values;
@property(nonatomic, readonly) BOOL standard;
@property(nonatomic, readonly) NSArray<NSString *> *shapeArguments;
@property(nonatomic, readonly) NSArray<NSString *> *mountainArguments;
@property(nonatomic, readonly) NSString *noiseSeed; // nil follows the main seed.
@property(nonatomic, readonly) NSString *shapeFile;
+ (instancetype)standard:(uint32_t)seed;
// Returns nil if a value is out of range.
+ (instancetype)seed:(uint32_t)seed numbers:(NSArray<NSNumber *> *)numbers;
+ (instancetype)load:(NSString *)path;
+ (BOOL)accepts:(double)number field:(NSUInteger)field;
- (BOOL)save:(NSString *)path error:(NSError **)error;
@end
