#include "Commands.hpp"
#include "Viewer.hpp"
#include <algorithm>
#include <cmath>
#include <stdexcept>

int recordedWidth(NSData *data) {
    return !data.length ? 0 : data.length % sizeof(Frame<96>) == 0 ? 96 : data.length % sizeof(Fine) == 0 ? 192 : 0;
}
NSUInteger frameBytes(int width) { return width == 96 ? sizeof(Frame<96>) : sizeof(Fine); }
static NSColor *rgb(unsigned c) {
    return [NSColor colorWithSRGBRed:(c >> 16) / 255.
                               green:((c >> 8) & 255) / 255.
                                blue:(c & 255) / 255.
                               alpha:1];
}
static void label(NSString *s, double x, double y, double size, unsigned color = 0xe4eef6) {
    [s drawAtPoint:NSMakePoint(x, y)
        withAttributes:@{
            NSForegroundColorAttributeName : rgb(color),
            NSFontAttributeName : [NSFont systemFontOfSize:size weight:NSFontWeightMedium]
        }];
}
static NSBitmapImageRep *bitmap(int w, int h) {
    return [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil
                                                   pixelsWide:w
                                                   pixelsHigh:h
                                                bitsPerSample:8
                                              samplesPerPixel:4
                                                     hasAlpha:YES
                                                     isPlanar:NO
                                               colorSpaceName:NSDeviceRGBColorSpace
                                                  bytesPerRow:4 * w
                                                 bitsPerPixel:32];
}
// Map and section buffers use a lower-left origin. Flip once into bitmap row order.
template <int W>
static void panel(const Frame<W> &f, int mode, NSRect rect, bool anomaly, bool reference = false) {
    constexpr int N = W;
    int h = mode ? 300 : N;
    auto pic = bitmap(N, h);
    const unsigned water[] = {0x08162b, 0x164468, 0x287e9e, 0x86c7d6, 0xe8f3f8, 0xffffff};
    const unsigned flow[] = {0x1ab6fb, 0x15568e, 0x101b2a, 0x913e35, 0xffbb58};
    const unsigned matched[] = {0x000882, 0x1a239d, 0x3b42a8, 0x5a61b7, 0x7a7ec6,
                                0x989ed2, 0xb6bae0, 0xd8d9eb, 0xf6f6f9};
    auto ramp = reference ? matched : mode == 1 ? flow : water;
    int last = reference ? 8 : mode == 1 ? 4 : 5;
    for (int y = 0; y < h; y++)
        for (int x = 0; x < N; x++) {
            int i = y * N + x;
            float value = mode == 0   ? (anomaly ? .5f + (f.path[i] - f.mean) / 60 : f.path[i] / 120)
                          : mode == 1 ? .5f + f.section[2 * i] / 4
                                      : f.section[2 * i + 1] / .6f;
            if (reference)
                value = f.path[i] / 80;
            float u = std::clamp(value, 0.f, 1.f) * last;
            int a = std::min(last - 1, int(u));
            auto dst = pic.bitmapData + 4 * ((h - 1 - y) * N + x);
            for (int j = 0; j < 3; j++) {
                int shift = 16 - 8 * j;
                int lo = (ramp[a] >> shift) & 255, hi = (ramp[a + 1] >> shift) & 255;
                dst[j] = lo + (hi - lo) * (u - a);
            }
            dst[3] = 255;
        }
    NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
    [pic drawInRect:rect];
}
template <int W> static void draw(const Frame<W> &f, NSSize size, bool anomaly, bool bm=false, bool compact=false) {
    [rgb(0x0b111b) setFill];
    NSRectFill(NSMakeRect(0, 0, size.width, size.height));
    double d = std::min((size.width - 84) / 2, size.height - 178), left = (size.width - 2 * d - 28) / 2,
           right = left + d + 28;
    double y = (size.height - d) / 2 - 4, top = y + d, h = d * (bm ? 3000. / 6400 : 1500. / 3360);
    label(compact ? @"BOMEX   /   16.7 m" : bm ? (W==96 ? @"BOMEX   /   66.7 m" : @"BOMEX   /   33.3 m") : W == 96 ? @"RF01    /    35 m" : @"RF01    /    17.5 m", left, top + 37, 17, 0x72d9d2);
    int t = round(f.t);
    label([NSString stringWithFormat:@"%02d:%02d:%02d     •     Mean %.1f g/m²     •     Peak |w| %.2f m/s",
                                     t / 3600, t / 60 % 60, t % 60, f.mean, f.peak],
          right, top + 37, 15);
    label(anomaly ? @"Liquid water path   /   departure from mean" : @"Liquid water path   /   overhead",
          left, top + 12, 16);
    label(@"Vertical velocity   /   central section", right, top + 12, 16);
    panel(f, 0, NSMakeRect(left, y, d, d), anomaly);
    panel(f, 1, NSMakeRect(right, top - h, d, h), false);
    panel(f, 2, NSMakeRect(right, y, d, h), false);
    label(@"Cloud liquid   /   same section", right, y + h + 5, 14);
    label(@"−2   ↓     0     ↑   +2 m/s", right + d - 153, top + 13, 12, 0xb2c8d7);
    label(@"0 – 0.6 g/kg", right + d - 81, y + h + 6, 12, 0xb2c8d7);
    label(compact ? (anomaly ? @"−30 to +30 g/m²    •    3.2 km square" : @"0 to 120 g/m²    •    3.2 km square") : bm ? (anomaly ? @"−30 to +30 g/m²    •    6.4 km square" : @"0 to 120 g/m²    •    6.4 km square") : anomaly ? @"−30 to +30 g/m²    •    3.36 km square" : @"0 to 120 g/m²    •    3.36 km square", left,
          y - 26, 13, 0xb2c8d7);
    label(compact ? @"3.2 km across   ×   3 km high   •   vertical ×0.5" : bm ? @"6.4 km across   ×   3 km high" : @"3.36 km across   ×   1.50 km high", right, y - 26, 13, 0xb2c8d7);
    label(compact ? @"Slice 1,617 m" : bm ? @"Slice 3,233 m" : @"Slice 1,697.5 m", left + d - 108, y - 26, 13, 0xffce65);
}

// The 101 reference frames are paired by display index only. The screen
// recording supplies no physical time axis.
template <int G>
static void triple(const Frame<G> &lo, const Fine &hi, NSSize size, int liveWidth, int savedWidth,
                   NSString *referenceDir) {
    [rgb(0x0b111b) setFill];
    NSRectFill(NSMakeRect(0, 0, size.width, size.height));
    double d = std::min((size.width - 88) / 3, size.height - 192);
    double left = (size.width - 3 * d - 36) / 2, step = d + 18, y = (size.height - d) / 2, top = y + d;
    int t = round(lo.t), j = ((t / 30 - 80) % 101 + 101) % 101;
    label([NSString
              stringWithFormat:@"Liquid water path     /     %02d:%02d:%02d", t / 3600, t / 60 % 60, t % 60],
          left, top + 45, 16, 0x72d9d2);
    label(liveWidth  ? [NSString stringWithFormat:@"Live    •    %g m", 3360. / liveWidth]
          : savedWidth == 192 ? @"17.5 m    •    Original"
                     : @"35 m    •    96²",
          left, top + 12, 16);
    label(savedWidth == 192 ? @"17.5 m    •    Inversion cooling" : @"17.5 m    •    192²", left + step, top + 12, 16);
    label([NSString stringWithFormat:@"PyCLES    •    clip %.2f s", 6 + j / 15.], left + 2 * step, top + 12,
          16);
    panel(lo, 0, NSMakeRect(left, y, d, d), false, true);
    panel(hi, 0, NSMakeRect(left + step, y, d, d), false, true);
    NSString *path = [referenceDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%04d.png", j]];
    auto ref = [[NSImage alloc] initWithContentsOfFile:path];
    if (!ref)
        label(@"Missing reference frame", left + 2 * step, y + d / 2, 14);
    [ref drawInRect:NSMakeRect(left + 2 * step, y, d, d)];
    label([NSString stringWithFormat:@"Mean %.1f g/m²", lo.mean], left, y - 27, 13, 0xb2c8d7);
    label([NSString stringWithFormat:@"Mean %.1f g/m²", hi.mean], left + step, y - 27, 13, 0xb2c8d7);
    label(@"Retimed clip   •   no model clock", left + 2 * step, y - 27, 13, 0xffce65);
    label(@"3.36 km square     /     Approximate reference colors     /     White above 80 g/m²", left,
          y - 54, 13, 0xb2c8d7);
}

template <int G>
static void compareFrames(const Frame<G> &lo, const Fine &hi, NSSize size, int mode, bool anomaly,
                          int liveWidth, int savedWidth, NSString *referenceDir, NSString *deckDir) {
    // The precomputed volume frames exist only for the comparison interval.
    if (mode == 5) {
        [rgb(0x0b111b) setFill];
        NSRectFill(NSMakeRect(0, 0, size.width, size.height));
        int sec = round(hi.t);
        double w = std::min(size.width - 60, (size.height - 162) * 16. / 9), h = w * 9 / 16;
        double x = (size.width - w) / 2, y = (size.height - h) / 2;
        auto path = [deckDir ?: @""
            stringByAppendingPathComponent:[NSString stringWithFormat:@"%d.png", sec / 30]];
        NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
        if (img)
            [img drawInRect:NSMakeRect(x, y, w, h)];
        else
            label(@"3D frames available from 40 to 90 minutes", x, y + h / 2, 16);
        label(@"RF01    /    Inversion cooling    /    Multiple scattering", x, y + h + 10, 16, 0x72d9d2);
        label([NSString stringWithFormat:@"%02d:%02d:%02d", sec / 3600, sec / 60 % 60, sec % 60], x + w - 80,
              y + h + 10, 16);
        label(@"17.5 × 17.5 × 5 m cells     •     2.65 km across     •     39° below horizontal", x, y - 24,
              13, 0xb2c8d7);
        return;
    }
    if (mode == 4) {
        triple(lo, hi, size, liveWidth, savedWidth, referenceDir);
        return;
    }
    if (mode == 2) {
        draw(lo, size, anomaly);
        return;
    }
    if (mode == 3) {
        draw(hi, size, anomaly);
        return;
    }
    [rgb(0x0b111b) setFill];
    NSRectFill(NSMakeRect(0, 0, size.width, size.height));
    double d = std::min((size.width - 84) / 2, size.height - 178);
    double left = (size.width - 2 * d - 28) / 2, right = left + d + 28;
    double y = (size.height - d) / 2, top = y + d, h = d * 1500 / 3360;
    int t = round(lo.t);
    label(@"DYCOMS-II    /    RF01", left, top + 37, 16, 0x72d9d2);
    label([NSString stringWithFormat:@"%02d:%02d:%02d     •     3.36 km × 3.36 km     •     5 m vertical",
                                     t / 3600, t / 60 % 60, t % 60],
          right, top + 37, 14);
    auto column = [&](auto &f, double x, NSString *name) {
        label(name, x, top + 9, 17);
        label([NSString stringWithFormat:@"Mean %.1f g/m²    •    Peak |w| %.2f m/s", f.mean, f.peak],
              x + d - 251, top + 11, 13, 0xb2c8d7);
        if (mode == 0)
            panel(f, 0, NSMakeRect(x, y, d, d), anomaly);
        else {
            panel(f, 1, NSMakeRect(x, top - h, d, h), false);
            panel(f, 2, NSMakeRect(x, y, d, h), false);
            label(@"Cloud liquid     0 – 0.6 g/kg", x, y + h + 6, 13);
        }
    };
    column(lo, left,
           liveWidth  ? [NSString stringWithFormat:@"Live    /    %g m", 3360. / liveWidth]
           : savedWidth == 192 ? @"Original"
                      : @"35 m   /   96²");
    column(hi, right, savedWidth == 192 ? @"Inversion cooling" : @"17.5 m   /   192²");
    label(mode      ? @"Vertical velocity    •    blue ↓ −2 to orange ↑ +2 m/s"
          : anomaly ? @"Liquid water path relative to mean    •    ±30 g/m²"
                    : @"Liquid water path    •    0 – 120 g/m²",
          left, y - 25, 13, 0xb2c8d7);
    label(mode ? @"Both sections at y = 1,697.5 m    •    1,500 m high"
               : @"Saved section    •    y = 1,697.5 m",
          right, y - 25, 13, 0xffce65);
}

@implementation Canvas
// Match the drawing rectangles in triple, compareFrames and draw.
- (int)maps:(NSRect *)r {
    auto size = self.bounds.size;
    int mode = self.detail && !self.bomex ? self.mode : 2;
    if (mode == 1 || mode == 5)
        return 0;
    bool trio = mode == 4, solo = mode == 2 || mode == 3;
    int count = trio ? 3 : solo ? 1 : 2;
    double d = trio ? std::min((size.width - 88) / 3, size.height - 192)
                    : std::min((size.width - 84) / 2, size.height - 178);
    double gap = trio ? 18 : 28;
    double x = (size.width - (trio ? 3 : 2) * d - (trio ? 36 : 28)) / 2;
    for (int i = 0; i < count; i++)
        r[i] = NSMakeRect(x + i * (d + gap), (size.height - d) / 2 - (solo ? 4 : 0), d, d);
    return count;
}
- (void)resetCursorRects {
    if (!self.showGuide)
        return;
    NSRect r[3];
    int n = [self maps:r];
    for (int i = 0; i < n; i++)
        [self addCursorRect:r[i] cursor:NSCursor.resizeUpDownCursor];
}
- (void)place:(NSPoint)p reset:(BOOL)reset {
    NSRect r[3];
    int n = [self maps:r];
    for (int i = 0; i < n; i++)
        if (self.dragging || NSPointInRect(p, r[i])) {
            self.guide = reset ? savedY : std::clamp((p.y - NSMinY(r[i])) / NSHeight(r[i]), 0., 1.);
            self.dragging = !reset;
            self.needsDisplay = YES;
            return;
        }
}
- (void)mouseDown:(NSEvent *)e {
    if (self.showGuide)
        [self place:[self convertPoint:e.locationInWindow fromView:nil] reset:e.clickCount == 2];
}
- (void)mouseDragged:(NSEvent *)e {
    if (self.dragging)
        [self place:[self convertPoint:e.locationInWindow fromView:nil] reset:NO];
}
- (void)mouseUp:(NSEvent *)e {
    self.dragging = NO;
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirty {
    if (!self.snapshotData) {
        [rgb(0x0b111b) setFill];
        NSRectFill(self.bounds);
        return;
    }
    auto renderFrame = [&](auto &first) {
        if (self.detail && !self.bomex) {
            auto &fine = ((const Fine *)self.detail.bytes)[self.index];
            compareFrames(first, fine, self.bounds.size, self.mode, self.anomaly, self.liveWidth,
                          self.savedWidth, self.referenceDir, self.deckDir);
        } else
            draw(first, self.bounds.size, self.anomaly, self.bomex, self.compact);
    };
    if (self.snapshotData.length == sizeof(Frame<96>))
        renderFrame(*(const Frame<96> *)self.snapshotData.bytes);
    else
        renderFrame(*(const Fine *)self.snapshotData.bytes);
    if (!self.showGuide)
        return;
    NSRect r[3];
    int n = [self maps:r];
    for (int i = 0; i < n; i++) {
        double x = NSMinX(r[i]), x1 = NSMaxX(r[i]), y = NSMinY(r[i]) + NSHeight(r[i]) * self.guide;
        double actual = NSMinY(r[i]) + NSHeight(r[i]) * savedY;
        if (fabs(y - actual) > 3) {
            [rgb(0x60ece3) setFill];
            NSRectFill(NSMakeRect(x - 4, actual - 1, 11, 2));
            NSRectFill(NSMakeRect(x1 - 7, actual - 1, 11, 2));
        }
        auto line = [NSBezierPath bezierPath];
        CGFloat dash[] = {5, 5};
        [line setLineDash:dash count:2 phase:0];
        [line moveToPoint:NSMakePoint(x, y)];
        [line lineToPoint:NSMakePoint(x1, y)];
        [rgb(0xffc452) setStroke];
        [line stroke];
        [rgb(0xffc452) setFill];
        for (double edge : {x, x1})
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(edge - 4, y - 4, 8, 8)] fill];
        if (i == 0 && (self.dragging || fabs(y - actual) > 3)) {
            double dy = y + 25 > NSMaxY(r[i]) ? y - 24 : y + 5;
            [rgb(0x0b111b) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x + 5, dy, 127, 19) xRadius:4
                                             yRadius:4] fill];
            label([NSString stringWithFormat:@"Guide    %.1f m", (self.compact ? 3200 : self.bomex ? 6400 : 3360) * self.guide], x + 12, dy + 2, 12,
                  0xffce65);
        }
    }
}
@end

// Saves every plot with the drawing code the window uses.
template <int W> static void savePlots(NSData *data, NSString *folder, NSData *second, int mode, NSString *reference) {
    const size_t count = data.length / sizeof(Frame<W>);
    if (second && second.length != count * sizeof(Fine))
        throw std::runtime_error("The second recording must have the same frames at 192 cells");
    for (size_t i = 0; i < count; i++) {
        @autoreleasepool {
            if (reference && count >= 181 && (i < 80 || i > 180))
                continue;
            int width = reference ? 1600 : 1160;
            auto bmp = bitmap(width, 720);
            [NSGraphicsContext saveGraphicsState];
            NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bmp];
            auto &s = ((const Frame<W> *)data.bytes)[i];
            if (second) {
                auto &f = ((const Fine *)second.bytes)[i];
                if (s.t != f.t)
                    throw std::runtime_error("The recordings have different times");
                compareFrames(s, f, NSMakeSize(width, 720), mode, false, 0, W, reference, nil);
            } else
                draw(s, NSMakeSize(1160, 720), false);
            [NSGraphicsContext restoreGraphicsState];
            NSString *path = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"%04lu.png", i]];
            if (![[bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path
                                                                                         atomically:YES])
                throw std::runtime_error("Cannot write the plots");
        }
    }
}
int commandPlots(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3 && argc != 5 && argc != 6)
            throw std::runtime_error("RF01 plots FIRST.bin DIR [SECOND.bin MODE [REFERENCE]]");
        [NSApplication sharedApplication];
        NSData *data = [NSData dataWithContentsOfFile:@(argv[1])];
        NSData *second = argc > 3 ? [NSData dataWithContentsOfFile:@(argv[3])] : nil;
        const int width = recordedWidth(data);
        if (!width || (argc > 3 && !second))
            throw std::runtime_error("Expected recordings saved by RF01 solve");
        NSString *reference = argc == 6 ? @(argv[5]) : nil;
        (width == 96 ? savePlots<96> : savePlots<192>)(data, @(argv[2]), second, argc > 3 ? atoi(argv[4]) : 0, reference);
        return 0;
    }
}
