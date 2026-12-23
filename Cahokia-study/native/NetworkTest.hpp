#pragma once
#import <Cocoa/Cocoa.h>
@class NetworkWindow;

// Drives the real network window offscreen and exits the process with 0 on
// success. The window's reference is nil in normal use, so its calls here do
// nothing. CAHOKIA_NETWORK_TEST names the output folder. See BUILD.md.
@interface NetworkTest : NSObject
// nil unless a test was requested. Call once the launch flags are known.
+ (instancetype)testForWindow:(NetworkWindow *)window;
- (void)rendered:(NSBitmapImageRep *)rep;
- (void)renderedReference:(NSBitmapImageRep *)rep;
// YES if the test chose what to show after a finished generation.
- (BOOL)cooked;
// Called when an animation ends.
- (void)recorded:(NSURL *)movie error:(NSString *)error;
- (void)save:(NSBitmapImageRep *)rep name:(NSString *)name;
// Prints the reason and exits with status 1.
- (void)fail:(NSString *)reason;
@end
