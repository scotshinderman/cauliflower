#import <Foundation/Foundation.h>

// One frame-one Basic Billowy cook at a time. All callbacks run on the main queue.
@interface SeedRun : NSObject
+(NSString*)study;
+(NSString*)rootForSeed:(NSString*)seed;
+(BOOL)ready:(NSString*)seed;
+(NSString*)defaultSeed;
@property(nonatomic,readonly) BOOL running;
@property(nonatomic,copy) void (^progress)(NSString*);
@property(nonatomic,copy) void (^finished)(NSString* seed,NSString* error);
-(void)start:(NSString*)seed;
-(void)cancel;
@end
