#import "NetworkCanvas.hpp"
#import "UIHelpers.hpp"
#include <algorithm>
#include <cmath>

static NSRect nodeBox(NSDictionary *n) {
    NSArray<NSNumber *> *at = n[@"at"];
    return NSMakeRect(14 + at[0].intValue * 213, 14 + at[1].intValue * 61, 181, 37);
}

@implementation NetworkCanvas {
    CGFloat _zoom;
    NSPoint _offset, _last;
    NSSize _previous;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame]))
        return nil;
    _zoom = 0;
    _offset = NSZeroPoint;
    _last = NSZeroPoint;
    _previous = NSZeroSize;
    return self;
}
- (BOOL)isFlipped {
    return YES;
}
- (void)fit {
    _previous = self.bounds.size;
    _zoom = MIN(_previous.width / 638., _previous.height / 675.);
    _offset =
        NSMakePoint((_previous.width - 638 * _zoom) / 2, (_previous.height - 675 * _zoom) / 2);
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirty {
    [cahokia_ui::srgbColor(.065, .08, .105) setFill];
    NSRectFill(self.bounds);
    if (!NSEqualSizes(self.bounds.size, _previous))
        [self fit];
    if (!_zoom)
        return;
    [NSGraphicsContext saveGraphicsState];
    auto tx = [NSAffineTransform transform];
    [tx translateXBy:_offset.x yBy:_offset.y];
    [tx scaleBy:_zoom];
    [tx concat];
    for (int y = 0; y < 675; y += 16)
        for (int x = 0; x < 638; x += 16) {
            [cahokia_ui::srgbColor(.15, .18, .21) setFill];
            NSRectFill(NSMakeRect(x, y, 1.4, 1.4));
        }
    // Reference tile has no HIP ports. Keep it separate from the network.
    auto tile = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(14, 14, 181, 66)
                                                xRadius:7
                                                yRadius:7];
    [(_disney ? cahokia_ui::srgbColor(.32, .22, .15) : cahokia_ui::srgbColor(.17, .15, .14))
        setFill];
    [tile fill];
    [cahokia_ui::amberColor() setStroke];
    tile.lineWidth = _disney ? 2 : 1;
    [tile stroke];
    [@"Disney VDB" drawAtPoint:NSMakePoint(26, 24)
                withAttributes:@{
                    NSFontAttributeName : [NSFont boldSystemFontOfSize:15],
                    NSForegroundColorAttributeName : cahokia_ui::amberColor()
                }];
    [@"External reference" drawAtPoint:NSMakePoint(26, 47)
                        withAttributes:@{
                            NSFontAttributeName : [NSFont systemFontOfSize:13],
                            NSForegroundColorAttributeName : NSColor.whiteColor
                        }];
    NSArray *names = [_nodes valueForKey:@"name"];
    for (NSDictionary *node in _nodes) {
        NSRect b = nodeBox(node);
        NSArray *inputs = node[@"inputs"];
        for (NSUInteger j = 0; j < inputs.count; j++) {
            NSUInteger i = [names indexOfObject:inputs[j]];
            if (i == NSNotFound)
                continue;
            NSRect a = nodeBox(_nodes[i]);
            BOOL active = !_disney && (i == _selected || node == _nodes[_selected]);
            NSColor *stroke = active ? cahokia_ui::tealColor() : cahokia_ui::srgbColor(.43, .51, .60);
            [stroke setStroke];
            [stroke setFill];
            auto path = [NSBezierPath bezierPath];
            CGFloat shift = (j - (inputs.count - 1) * .5) * 31;
            NSPoint p, q;
            if (b.origin.x - a.origin.x > 300) {
                p = NSMakePoint(NSMidX(a), NSMaxY(a));
                q = NSMakePoint(NSMidX(b), NSMaxY(b));
                [path moveToPoint:p];
                [path lineToPoint:NSMakePoint(p.x, 668)];
                [path lineToPoint:NSMakePoint(q.x, 668)];
                [path lineToPoint:q];
            } else if (a.origin.x == b.origin.x && fabs(a.origin.y - b.origin.y) < 65) {
                BOOL down = b.origin.y > a.origin.y;
                p = NSMakePoint(NSMidX(a), down ? NSMaxY(a) : NSMinY(a));
                q = NSMakePoint(NSMidX(b) + shift, down ? NSMinY(b) : NSMaxY(b));
                [path moveToPoint:p];
                [path lineToPoint:q];
            } else {
                // Long links use the inter-column gutter, including the clip bypass.
                BOOL right = NSMidX(b) > NSMidX(a);
                if (a.origin.x == b.origin.x)
                    right = NSMidX(b) > 400;
                p = NSMakePoint(right ? NSMaxX(a) : NSMinX(a), NSMidY(a));
                q = NSMakePoint((right != (a.origin.x == b.origin.x)) ? NSMinX(b) : NSMaxX(b),
                                NSMidY(b) + shift * .25);
                CGFloat gutter = p.x + (right ? 1 : -1) * (a.origin.x == b.origin.x ? 8 : 20);
                [path moveToPoint:p];
                [path lineToPoint:NSMakePoint(gutter, p.y)];
                [path lineToPoint:NSMakePoint(gutter, q.y)];
                [path lineToPoint:q];
            }
            path.lineWidth = active ? 2.4 : 1.35;
            [path stroke];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(q.x - 3.5, q.y - 3.5, 7, 7)] fill];
        }
    }
    for (NSUInteger i = 0; i < _nodes.count; i++) {
        NSRect box = nodeBox(_nodes[i]);
        BOOL selected = !_disney && i == _selected;
        auto path = [NSBezierPath bezierPathWithRoundedRect:box xRadius:6 yRadius:6];
        [(selected ? cahokia_ui::srgbColor(.10, .29, .32) : cahokia_ui::srgbColor(.14, .17, .215))
            setFill];
        [path fill];
        [(selected ? cahokia_ui::tealColor() : cahokia_ui::srgbColor(.26, .31, .37)) setStroke];
        path.lineWidth = selected ? 2 : 1;
        [path stroke];
        [((i == 17 || i == 18 || i == 20 || i >= 26) ? cahokia_ui::srgbColor(.48, .53, .60)
                                                      : cahokia_ui::tealColor()) setFill];
        NSRectFill(NSMakeRect(box.origin.x + 6, box.origin.y + 8, 3, 21));
        NSString *name = _nodes[i][@"name"];
        if ([name isEqual:@"HERO_CLOUD_AMBIEND_OCCLUSION"])
            name = @"HERO · Ambient occlusion";
        CGFloat font =
            MIN(14., 14 * 157 /
                         [name sizeWithAttributes:@{
                             NSFontAttributeName : [NSFont systemFontOfSize:14
                                                                     weight:NSFontWeightMedium]
                         }]
                             .width);
        [name drawAtPoint:NSMakePoint(box.origin.x + 15, NSMidY(box) - font * .62)
            withAttributes:@{
                NSFontAttributeName : [NSFont systemFontOfSize:font weight:NSFontWeightMedium],
                NSForegroundColorAttributeName : selected ? NSColor.whiteColor
                                                          : cahokia_ui::srgbColor(.83, .87, .93)
            }];
    }
    [NSGraphicsContext restoreGraphicsState];
}
- (void)mouseDown:(NSEvent *)e {
    _last = [self convertPoint:e.locationInWindow fromView:nil];
    auto p = NSMakePoint((_last.x - _offset.x) / _zoom, (_last.y - _offset.y) / _zoom);
    if (NSPointInRect(p, NSMakeRect(14, 14, 181, 66))) {
        self.showDisney();
        return;
    }
    for (NSUInteger i = 0; i < _nodes.count; i++)
        if (NSPointInRect(p, nodeBox(_nodes[i]))) {
            self.choose(i);
            break;
        }
}
- (void)mouseDragged:(NSEvent *)e {
    auto p = [self convertPoint:e.locationInWindow fromView:nil];
    _offset.x += p.x - _last.x;
    _offset.y += p.y - _last.y;
    _last = p;
    self.needsDisplay = YES;
}
- (void)zoomBy:(CGFloat)factor event:(NSEvent *)e {
    auto p = [self convertPoint:e.locationInWindow fromView:nil];
    CGFloat scale = std::clamp(_zoom * factor, .4, 3.) / _zoom;
    _offset.x = p.x + (_offset.x - p.x) * scale;
    _offset.y = p.y + (_offset.y - p.y) * scale;
    _zoom *= scale;
    self.needsDisplay = YES;
}
- (void)magnifyWithEvent:(NSEvent *)e {
    [self zoomBy:1 + e.magnification event:e];
}
- (void)scrollWheel:(NSEvent *)e {
    [self zoomBy:exp(e.scrollingDeltaY * .012) event:e];
}
@end
