#pragma once
#import "SeedSettings.hpp"

// One frame-one Basic Billowy cook at a time. All callbacks run on the main queue.
//
// A run ID names a folder: "42" for the standard settings or "42-1" for an
// edited version of the same seed. Its settings.json holds the parameters.
@interface SeedRun : NSObject
+ (BOOL)sparse;
+ (NSString *)study;
+ (NSString *)rootForRun:(NSString *)run;
// nil if the run is unknown or its settings are invalid. A plain seed without
// a settings file uses the standard settings.
+ (SeedSettings *)settings:(NSString *)run;
// The existing run with these settings, or the next unused ID.
+ (NSString *)runFor:(SeedSettings *)settings;
+ (BOOL)ready:(NSString *)run;
+ (NSString *)defaultRun;
@property(nonatomic, readonly) BOOL running;
@property(nonatomic, copy) void (^progress)(NSString *);
@property(nonatomic, copy) void (^finished)(NSString *run, NSString *error);
- (void)start:(SeedSettings *)settings previous:(NSString *)previous;
- (void)cancel;
@end
