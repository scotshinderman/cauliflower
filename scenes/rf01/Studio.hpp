#pragma once
#import <Cocoa/Cocoa.h>
@interface Studio : NSWindowController <NSWindowDelegate>
- (void)present:(int)seconds live:(BOOL)useLive;
- (void)beginLive:(int)n;
- (void)appendVolume:(NSData *)compressed;
- (void)showHybrid;
- (void)smokeTest;
@end
