#pragma once
#import "HeroWindow.hpp"

// One movie of the evolving cloud at a time. Callbacks run on the main queue.
@interface MovieRun : NSObject
@property(nonatomic, readonly) BOOL running;
@property(nonatomic, copy) void (^progress)(NSString *);
// The error is nil on success and "Cancelled" after cancel.
@property(nonatomic, copy) void (^finished)(NSURL *movie, NSString *error);
- (void)start:(NSString *)cloud preview:(HeroPreview *)preview shot:(cloud::Animation)shot to:(NSURL *)movie;
- (void)cancel;
@end
// Save panel options for the length and quality, starting from the given shot.
@interface MovieOptions : NSView
- (instancetype)initWithShot:(cloud::Animation)shot;
- (cloud::Animation)shot;
@end
