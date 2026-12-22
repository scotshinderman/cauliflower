#pragma once
#include "Cloud.hpp"
#import <Cocoa/Cocoa.h>

namespace cloud::ui {
// Packed 8-bit RGB rows. Returns nil if AppKit cannot allocate the bitmap.
NSBitmapImageRep *bitmap(unsigned width, unsigned height, const std::vector<unsigned char> &rgb);
// Default offline display response. Throws on failure.
NSBitmapImageRep *bitmap(const Image &image);
NSImage *picture(NSBitmapImageRep *rep);
bool writePNG(NSBitmapImageRep *rep, NSString *path);
void savePNG(const Image &image, const std::string &path);
} // namespace cloud::ui
