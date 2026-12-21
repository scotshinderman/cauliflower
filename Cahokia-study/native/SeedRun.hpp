#import <Foundation/Foundation.h>

// One frame-one Basic Billowy cook at a time. All callbacks run on the main queue.
@interface SeedRun : NSObject
+ (BOOL)sparse;
+ (NSString *)study;
+ (NSString *)rootForSeed:(NSString *)seed;
+ (BOOL)ready:(NSString *)seed;
+ (NSString *)defaultSeed;
@property(nonatomic, readonly) BOOL running;
@property(nonatomic, copy) void (^progress)(NSString *);
@property(nonatomic, copy) void (^finished)(NSString *seed, NSString *error);
// Run keys keep the original numeric folder for the stock preset.
+ (NSArray<NSString *> *)parameters:(NSString *)key;
+ (NSString *)shapeFile:(NSString *)key;
- (void)start:(NSString *)key previous:(NSString *)previous;
- (void)cancel;
@end
