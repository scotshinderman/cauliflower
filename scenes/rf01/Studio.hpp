#pragma once
#import <Cocoa/Cocoa.h>
@interface Studio : NSWindowController <NSWindowDelegate>
@property(nonatomic, copy) NSString *volumes; // Saved .lwc frames. May be nil.
- (void)present:(int)seconds live:(BOOL)useLive;
- (void)beginLive:(int)n bomex:(BOOL)bm compact:(BOOL)compact;
- (void)appendVolume:(id)volume at:(int)seconds;
- (void)smokeTest;
@end
