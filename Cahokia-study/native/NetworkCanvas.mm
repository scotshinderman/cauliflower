#import "NetworkCanvas.hpp"
#include <algorithm>
#include <cmath>
#include <initializer_list>
using namespace network::theme;

// build_network.py owns the links, input order and layout. The Disney source is
// a viewer reference and is deliberately outside the 28 SOPs.
static constexpr CGFloat margin = 14, columnWidth = 213, rowHeight = 40;
static constexpr NSSize box = {181, 26};
static constexpr NSSize graph = {2 * margin + 2 * columnWidth + box.width,
                                 2 * margin + 20 * rowHeight + box.height};
static constexpr NSRect disneyTile = {{margin, margin}, {box.width, 66}};
static int column(NSDictionary *n) { return [n[@"at"][0] intValue]; }
static int row(NSDictionary *n) { return [n[@"at"][1] intValue]; }
static NSRect nodeBox(NSDictionary *n) {
    return {{margin + column(n) * columnWidth, margin + row(n) * rowHeight}, box};
}
// Draw a line with rounded corners and an arrowhead.
static void drawWire(std::initializer_list<NSPoint> points, CGFloat width) {
    auto path = [NSBezierPath bezierPath];
    const NSPoint *p = points.begin();
    const size_t last = points.size() - 1;
    [path moveToPoint:p[0]];
    for (size_t i = 1; i < last; ++i)
        [path appendBezierPathWithArcFromPoint:p[i] toPoint:p[i + 1] radius:4];
    const NSPoint tip = p[last], from = p[last - 1];
    const CGFloat length = std::hypot(tip.x - from.x, tip.y - from.y);
    const NSPoint along = {(tip.x - from.x) / length, (tip.y - from.y) / length};
    const NSPoint neck = {tip.x - 5 * along.x, tip.y - 5 * along.y};
    [path lineToPoint:neck];
    path.lineWidth = width;
    [path stroke];
    auto head = [NSBezierPath bezierPath];
    [head moveToPoint:tip];
    [head lineToPoint:NSMakePoint(neck.x - 3.5 * along.y, neck.y + 3.5 * along.x)];
    [head lineToPoint:NSMakePoint(neck.x + 3.5 * along.y, neck.y - 3.5 * along.x)];
    [head closePath];
    [head fill];
}
@implementation NetworkCanvas {
    CGFloat _zoom;
    NSPoint _offset, _last;
    NSSize _previous;
}
- (BOOL)isFlipped {
    return YES;
}
- (void)fit {
    _previous = self.bounds.size;
    _zoom = MIN(_previous.width / graph.width, _previous.height / graph.height);
    _offset = NSMakePoint((_previous.width - graph.width * _zoom) / 2,
                          (_previous.height - graph.height * _zoom) / 2);
    self.needsDisplay = YES;
}
// Links leave the bottom of a node and enter the top of a lower one. A link that
// skips nodes in its own column runs down the gutter to the right instead.
- (void)drawLinks:(BOOL)highlighted {
    NSArray *names = [_nodes valueForKey:@"name"];
    for (NSDictionary *node in _nodes) {
        const NSRect b = nodeBox(node);
        NSMutableArray<NSDictionary *> *sources = [NSMutableArray array];
        BOOL above = NO; // An input directly above takes the middle of the node.
        for (NSString *name in node[@"inputs"]) {
            NSUInteger i = [names indexOfObject:name];
            if (i == NSNotFound)
                continue;
            [sources addObject:_nodes[i]];
            above |= column(_nodes[i]) == column(node);
        }
        for (NSDictionary *source in sources) {
            const BOOL active = !_disney && (source == _nodes[_selected] || node == _nodes[_selected]);
            if (active != highlighted)
                continue;
            const NSRect a = nodeBox(source);
            const CGFloat width = active ? 2.4 : 1.35;
            NSColor *stroke = active ? teal() : color(.43, .51, .60);
            [stroke setStroke];
            [stroke setFill];
            const NSPoint out = {NSMidX(a), NSMaxY(a)};
            const int across = column(source) - column(node);
            if (across) {
                const CGFloat x = NSMidX(b) + (above ? (across < 0 ? -55 : 55) : 0);
                const CGFloat y = NSMinY(b) - (rowHeight - box.height) / 2;
                drawWire({out, {out.x, y}, {x, y}, {x, NSMinY(b)}}, width);
            } else if (row(node) == row(source) + 1) {
                drawWire({out, {out.x, NSMinY(b)}}, width);
            } else {
                const CGFloat gutter = NSMaxX(a) + 16;
                drawWire({{NSMaxX(a), NSMidY(a)}, {gutter, NSMidY(a)}, {gutter, NSMidY(b)},
                          {NSMaxX(b), NSMidY(b)}}, width);
            }
        }
    }
}
- (void)drawRect:(NSRect)dirty {
    [color(.065, .08, .105) setFill];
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
    for (int y = 0; y < graph.height; y += 16)
        for (int x = 0; x < graph.width; x += 16) {
            [color(.15, .18, .21) setFill];
            NSRectFill(NSMakeRect(x, y, 1.4, 1.4));
        }
    // Reference tile has no HIP ports. Keep it separate from the network.
    auto tile = [NSBezierPath bezierPathWithRoundedRect:disneyTile xRadius:7 yRadius:7];
    [(_disney ? color(.32, .22, .15) : color(.17, .15, .14)) setFill];
    [tile fill];
    [amber() setStroke];
    tile.lineWidth = _disney ? 2 : 1;
    [tile stroke];
    [@"Disney VDB" drawAtPoint:NSMakePoint(26, 24)
                withAttributes:@{
                    NSFontAttributeName : [NSFont boldSystemFontOfSize:15],
                    NSForegroundColorAttributeName : amber()
                }];
    [@"External reference" drawAtPoint:NSMakePoint(26, 47)
                        withAttributes:@{
                            NSFontAttributeName : [NSFont systemFontOfSize:13],
                            NSForegroundColorAttributeName : NSColor.whiteColor
                        }];
    // Highlighted links go on top of the others.
    [self drawLinks:NO];
    [self drawLinks:YES];
    for (NSUInteger i = 0; i < _nodes.count; i++) {
        NSRect frame = nodeBox(_nodes[i]);
        BOOL selected = !_disney && i == _selected;
        auto path = [NSBezierPath bezierPathWithRoundedRect:frame xRadius:6 yRadius:6];
        [(selected ? color(.10, .29, .32) : color(.14, .17, .215)) setFill];
        [path fill];
        [(selected ? teal() : color(.26, .31, .37)) setStroke];
        path.lineWidth = selected ? 2 : 1;
        [path stroke];
        [((i == 17 || i == 18 || i == 20 || i >= 26) ? color(.48, .53, .60) : teal()) setFill];
        NSRectFill(NSMakeRect(frame.origin.x + 6, frame.origin.y + 5, 3, 16));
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
        [name drawAtPoint:NSMakePoint(frame.origin.x + 15, NSMidY(frame) - font * .62)
            withAttributes:@{
                NSFontAttributeName : [NSFont systemFontOfSize:font weight:NSFontWeightMedium],
                NSForegroundColorAttributeName : selected ? NSColor.whiteColor
                                                          : color(.83, .87, .93)
            }];
    }
    [NSGraphicsContext restoreGraphicsState];
}
- (void)mouseDown:(NSEvent *)e {
    _last = [self convertPoint:e.locationInWindow fromView:nil];
    auto p = NSMakePoint((_last.x - _offset.x) / _zoom, (_last.y - _offset.y) / _zoom);
    if (NSPointInRect(p, disneyTile)) {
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
