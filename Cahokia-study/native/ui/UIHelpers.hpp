#pragma once
#import <Cocoa/Cocoa.h>
#include "Cloud.hpp"

namespace cahokia_ui {
NSBitmapImageRep *bitmapFromImage(const cloud::Image &img);
NSImage *pictureFromBitmap(NSBitmapImageRep *rep);
NSColor *srgbColor(double r, double g, double b);
NSColor *tealColor();
NSColor *amberColor();
} // namespace cahokia_ui
