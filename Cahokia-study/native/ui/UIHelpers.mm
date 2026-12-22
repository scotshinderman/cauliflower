#import "UIHelpers.hpp"
#include <cstring>
#include <stdexcept>

namespace cahokia_ui {
NSBitmapImageRep *bitmapFromImage(const cloud::Image &img) {
    auto bytes = img.rgb();
    auto rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil
                                                       pixelsWide:img.width
                                                       pixelsHigh:img.height
                                                    bitsPerSample:8
                                                  samplesPerPixel:3
                                                         hasAlpha:NO
                                                         isPlanar:NO
                                                   colorSpaceName:NSDeviceRGBColorSpace
                                                      bytesPerRow:img.width * 3
                                                     bitsPerPixel:24];
    if (!rep)
        throw std::runtime_error("Cannot allocate display bitmap");
    std::memcpy(rep.bitmapData, bytes.data(), bytes.size());
    return rep;
}

NSImage *pictureFromBitmap(NSBitmapImageRep *rep) {
    auto image = [[NSImage alloc] initWithSize:rep.size];
    [image addRepresentation:rep];
    return image;
}

NSColor *srgbColor(double r, double g, double b) {
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1];
}

NSColor *tealColor() { return srgbColor(.32, .86, .77); }
NSColor *amberColor() { return srgbColor(1, .73, .43); }
} // namespace cahokia_ui
