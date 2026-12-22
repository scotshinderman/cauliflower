#pragma once
#import <Cocoa/Cocoa.h>

namespace network::theme {
inline NSColor *color(double r, double g, double b) {
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1];
}
inline NSColor *teal() { return color(.32, .86, .77); }
inline NSColor *amber() { return color(1, .73, .43); }
} // namespace network::theme

@interface NetworkCanvas : NSView
@property(nonatomic, copy) NSArray<NSDictionary *> *nodes;
@property(nonatomic, copy) void (^choose)(NSInteger);
@property(nonatomic) NSInteger selected;
@property(nonatomic) BOOL disney;
@property(nonatomic, copy) void (^showDisney)(void);
- (void)fit;
@end
