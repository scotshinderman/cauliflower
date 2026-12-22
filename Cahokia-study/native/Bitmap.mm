#include "Bitmap.hpp"
#include <cstring>
#include <stdexcept>

namespace cloud::ui {
NSBitmapImageRep *bitmap(unsigned width, unsigned height, const std::vector<unsigned char> &rgb) {
    auto rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil
                                                       pixelsWide:width
                                                       pixelsHigh:height
                                                    bitsPerSample:8
                                                  samplesPerPixel:3
                                                         hasAlpha:NO
                                                         isPlanar:NO
                                                   colorSpaceName:NSDeviceRGBColorSpace
                                                      bytesPerRow:width * 3
                                                     bitsPerPixel:24];
    if (rep)
        std::memcpy(rep.bitmapData, rgb.data(), rgb.size());
    return rep;
}
NSBitmapImageRep *bitmap(const Image &image) {
    auto rep = bitmap(image.width, image.height, image.rgb());
    if (!rep)
        throw std::runtime_error("Cannot allocate display bitmap");
    return rep;
}
NSImage *picture(NSBitmapImageRep *rep) {
    auto image = [[NSImage alloc] initWithSize:rep.size];
    [image addRepresentation:rep];
    return image;
}
bool writePNG(NSBitmapImageRep *rep, NSString *path) {
    return [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:path
         atomically:YES];
}
void savePNG(const Image &image, const std::string &path) {
    if (!writePNG(bitmap(image), [NSString stringWithUTF8String:path.c_str()]))
        throw std::runtime_error("Cannot write " + path);
}
} // namespace cloud::ui
