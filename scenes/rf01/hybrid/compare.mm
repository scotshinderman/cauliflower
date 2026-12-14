#include "Movie.hpp"
// Assemble already rendered fields without adjusting brightness or framing.
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 3)
            return 1;
        NSString *root = @(argv[1]), *angle = @(argv[2]);
        int width = [angle isEqual:@"oblique"] ? 512 : 640, h = width * 9 / 16, bar = 36;
        int count = argc == 4 ? atoi(argv[3]) : 37;
        NSString *base = [root stringByAppendingPathComponent:angle];
        Movie film([NSURL fileURLWithPath:[base stringByAppendingPathExtension:@"mp4"]], 2 * width,
                   2 * (h + bar), 6);
        NSArray *labels = @[
            @"A    Procedural guides", @"B    Quiet release", @"C    Projected updraft",
            @"C    Passive liquid in the same flow"
        ];
        NSArray *names = @[ @"A", @"B", @"C", @"passive" ];
        for (int i = 0; i < count; i++)
            @autoreleasepool {
                auto bmp = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                   pixelsWide:2 * width
                                                                   pixelsHigh:2 * (h + bar)
                                                                bitsPerSample:8
                                                              samplesPerPixel:4
                                                                     hasAlpha:YES
                                                                     isPlanar:NO
                                                               colorSpaceName:NSDeviceRGBColorSpace
                                                                  bytesPerRow:8 * width
                                                                 bitsPerPixel:32];
                [NSGraphicsContext saveGraphicsState];
                NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bmp];
                [[NSColor colorWithSRGBRed:.05 green:.095 blue:.16 alpha:1] setFill];
                NSRectFill(NSMakeRect(0, 0, width * 2, (h + bar) * 2));
                for (int j = 0; j < 4; j++) {
                    int x = j % 2 * width, y = (1 - j / 2) * (h + bar);
                    NSString *path = [NSString stringWithFormat:@"%@/%@/%@/%d.png", root, names[j], angle, i];
                    auto image = [[NSImage alloc] initWithContentsOfFile:path];
                    if (!image) {
                        NSLog(@"Missing %@", path);
                        return 3;
                    }
                    [image drawInRect:NSMakeRect(x, y, width, h)];
                    [labels[j] drawAtPoint:NSMakePoint(x + 15, y + h + 8)
                            withAttributes:@{
                                NSFontAttributeName : [NSFont systemFontOfSize:16
                                                                        weight:NSFontWeightSemibold],
                                NSForegroundColorAttributeName : NSColor.whiteColor
                            }];
                    [[NSString stringWithFormat:@"%02d:%02d", i / 12, i * 5 % 60]
                           drawAtPoint:NSMakePoint(x + width - 74, y + h + 8)
                        withAttributes:@{
                            NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:16
                                                                                   weight:NSFontWeightMedium],
                            NSForegroundColorAttributeName : NSColor.systemTealColor
                        }];
                }
                [NSGraphicsContext restoreGraphicsState];
                film.append(bmp, [] { return false; });
                if (i == 0 || i == 24 || i == count - 1)
                    [[bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                        writeToFile:[NSString stringWithFormat:@"%@-%d.png", base, i * 5]
                         atomically:YES];
            }
        film.finish();
    }
}
