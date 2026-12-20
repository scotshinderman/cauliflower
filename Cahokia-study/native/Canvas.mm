#import "Canvas.hpp"
using namespace graph;

namespace {
NSColor *ink(float r, float g, float b) {
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1];
}
NSRect box(int n) {
    if (n == source)
        return NSMakeRect(10, 254, 99, 44);
    if (piece(n))
        return NSMakeRect(146, 14 + (n - 1) * 48, 122, 36);
    return NSMakeRect(310, 210 + 92 * (n - merge), 104, 44);
}
NSPoint center(NSRect r) { return NSMakePoint(NSMidX(r), NSMidY(r)); }
void dot(NSPoint p, double radius, NSColor *color) {
    [color setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(p.x - radius, p.y - radius, radius * 2,
                                                       radius * 2)] fill];
}
void link(int a, int b, NSColor *color, bool active) {
    auto r = box(a), s = box(b);
    NSBezierPath *line = [NSBezierPath bezierPath];
    if (a >= merge) {
        [line moveToPoint:NSMakePoint(NSMidX(r), NSMaxY(r))];
        [line lineToPoint:NSMakePoint(NSMidX(s), NSMinY(s))];
    } else {
        auto p = NSMakePoint(NSMaxX(r), NSMidY(r)), q = NSMakePoint(NSMinX(s), NSMidY(s));
        [line moveToPoint:p];
        [line curveToPoint:q
             controlPoint1:NSMakePoint(p.x + 29, p.y)
             controlPoint2:NSMakePoint(q.x - 29, q.y)];
    }
    [color setStroke];
    line.lineWidth = active ? 2 : 1;
    [line stroke];
}
} // namespace
@implementation GraphCanvas {
    Recipe _r;
    CGFloat _zoom;
    NSPoint _offset, _last;
    NSSize _previous;
}
- (BOOL)isFlipped {
    return YES;
}
- (void)update:(const Recipe &)recipe {
    _r = recipe;
    self.needsDisplay = YES;
}
- (void)fit {
    _previous = self.bounds.size;
    _zoom = MIN(_previous.width / 424., _previous.height / 544.);
    _offset =
        NSMakePoint((_previous.width - 424 * _zoom) / 2, (_previous.height - 544 * _zoom) / 2);
    self.needsDisplay = YES;
}
- (NSPoint)centerOfNode:(int)n {
    auto p = center(box(n));
    return NSMakePoint(_offset.x + p.x * _zoom, _offset.y + p.y * _zoom);
}
- (void)drawRect:(NSRect)rect {
    [ink(.075, .09, .12) setFill];
    NSRectFill(self.bounds);
    if (!NSEqualSizes(self.bounds.size, _previous))
        [self fit];
    if (_r.parts.empty() || !_zoom)
        return;
    [NSGraphicsContext saveGraphicsState];
    auto tx = [NSAffineTransform transform];
    [tx translateXBy:_offset.x yBy:_offset.y];
    [tx scaleBy:_zoom];
    [tx concat];
    NSColor *cyan = ink(.34, .82, .88), *muted = ink(.32, .39, .48), *dim = ink(.18, .22, .28);
    for (int n = first; n < merge; n++) {
        bool on = _r.parts[n - 1].enabled;
        auto color = on ? (_selected == n ? cyan : muted) : dim;
        link(source, n, color, n == _selected);
        link(n, merge, color, n == _selected);
    }
    link(merge, deform, cyan, true);
    link(deform, output, cyan, true);
    for (int n = 0; n <= output; n++) {
        NSRect r = box(n);
        bool off = (piece(n) && !_r.parts[n - 1].enabled) || (n == deform && !_r.motion);
        auto path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:7 yRadius:7];
        [(n == _selected ? ink(.10, .28, .34)
          : off          ? ink(.10, .12, .16)
                         : ink(.15, .19, .25)) setFill];
        [path fill];
        [(n == _selected ? cyan : muted) setStroke];
        path.lineWidth = n == _selected ? 2 : .8;
        [path stroke];
        bool toggle = piece(n) || n == deform;
        if (toggle)
            dot(NSMakePoint(r.origin.x + 13, NSMidY(r)), 4, off ? muted : cyan);
        NSString *label = title(n, _r);
        NSDictionary *attrs = @{
            NSFontAttributeName : [NSFont systemFontOfSize:12 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName : off ? ink(.57, .62, .7) : NSColor.whiteColor
        };
        NSSize size = [label sizeWithAttributes:attrs];
        [label drawAtPoint:NSMakePoint(toggle ? r.origin.x + 24 : NSMidX(r) - size.width / 2,
                                       NSMidY(r) - size.height / 2)
            withAttributes:attrs];
    }
    [NSGraphicsContext restoreGraphicsState];
}
- (void)mouseDown:(NSEvent *)e {
    _last = [self convertPoint:e.locationInWindow fromView:nil];
    NSPoint p = NSMakePoint((_last.x - _offset.x) / _zoom, (_last.y - _offset.y) / _zoom);
    for (int n = 0; n <= output; n++)
        if (NSPointInRect(p, box(n))) {
            if ((piece(n) || n == deform) && p.x < box(n).origin.x + 22)
                self.toggle(n);
            else
                self.choose(n);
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
