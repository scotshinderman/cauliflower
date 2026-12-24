#pragma once
#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#include <functional>

// Feed 8-bit RGB or RGBA bitmaps to the system H.264 encoder on the render queue.
// Publish the final file only after the last frame and MP4 index are safely written.
class Movie {
    AVAssetWriter *writer;
    AVAssetWriterInput *track;
    AVAssetWriterInputPixelBufferAdaptor *adapter;
    NSURL *temp, *destination;
    int fps, count;
    bool complete;
    void check(bool ok);

  public:
    Movie(NSURL *url, int width, int height, int rate);
    // Discards the movie unless finish() succeeded.
    ~Movie();
    // Returns without adding the frame if cancelled while waiting.
    void append(NSBitmapImageRep *image, std::function<bool()> cancel);
    void finish();
};
