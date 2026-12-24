#pragma once
#import <Cocoa/Cocoa.h>

namespace network::theme {
NSColor *color(double r, double g, double b);
NSColor *teal();
NSColor *amber();
} // namespace network::theme

@interface NetworkCanvas : NSView
@property(nonatomic, copy) NSArray<NSDictionary *> *nodes;
@property(nonatomic, copy) void (^choose)(NSInteger);
@property(nonatomic) NSInteger selected;
- (void)fit;
@end
