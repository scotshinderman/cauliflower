#pragma once
#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#include <stdexcept>
#include <functional>

// Feed 8-bit RGB or RGBA bitmaps to the system H.264 encoder on the render queue.
// Publish the final file only after the last frame and MP4 index are safely written.
class Movie {
    AVAssetWriter *writer;
    AVAssetWriterInput *track;
    AVAssetWriterInputPixelBufferAdaptor *adapter;
    NSURL *temp, *destination;
    int fps, count = 0;
    bool complete = false;
    void check(bool ok) {
        if (!ok)
            throw std::runtime_error(writer.error ? writer.error.localizedDescription.UTF8String
                                                  : "Movie encoding failed");
    }

  public:
    Movie(NSURL *url, int width, int height, int rate) : destination(url), fps(rate) {
        temp = [[url URLByDeletingLastPathComponent]
            URLByAppendingPathComponent:[NSString stringWithFormat:@".%@.mp4", NSUUID.UUID.UUIDString]];
        NSError *error = nil;
        writer = [AVAssetWriter assetWriterWithURL:temp fileType:AVFileTypeMPEG4 error:&error];
        if (!writer)
            throw std::runtime_error(error.localizedDescription.UTF8String);
        track =
            [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
                                               outputSettings:@{
                                                   AVVideoCodecKey : AVVideoCodecTypeH264,
                                                   AVVideoWidthKey : @(width),
                                                   AVVideoHeightKey : @(height),
                                                   AVVideoCompressionPropertiesKey :
                                                       @{AVVideoAverageBitRateKey : @(width * height * 10)}
                                               }];
        adapter = [AVAssetWriterInputPixelBufferAdaptor
            assetWriterInputPixelBufferAdaptorWithAssetWriterInput:track
                                       sourcePixelBufferAttributes:@{
                                           (NSString *)
                                           kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA),
                                           (NSString *)kCVPixelBufferWidthKey : @(width),
                                           (NSString *)kCVPixelBufferHeightKey : @(height)
                                       }];
        check([writer canAddInput:track]);
        [writer addInput:track];
        check([writer startWriting]);
        [writer startSessionAtSourceTime:kCMTimeZero];
    }
    ~Movie() {
        if (!complete) {
            if (writer.status == AVAssetWriterStatusWriting)
                [writer cancelWriting];
            [NSFileManager.defaultManager removeItemAtURL:temp error:nil];
        }
    }
    void append(NSBitmapImageRep *image, std::function<bool()> cancel) {
        for (int i = 0; !track.readyForMoreMediaData; i++) {
            if (cancel())
                return;
            check(i < 3000 && writer.status == AVAssetWriterStatusWriting);
            [NSThread sleepForTimeInterval:.01];
        }
        CVPixelBufferRef pixel = nullptr;
        check(CVPixelBufferPoolCreatePixelBuffer(NULL, adapter.pixelBufferPool, &pixel) == kCVReturnSuccess);
        CVPixelBufferLockBaseAddress(pixel, 0);
        for (int y = 0; y < image.pixelsHigh; y++) {
            auto src = image.bitmapData + y * image.bytesPerRow;
            auto dst = (uint8_t *)CVPixelBufferGetBaseAddress(pixel) + y * CVPixelBufferGetBytesPerRow(pixel);
            for (int x = 0; x < image.pixelsWide; x++, src += image.samplesPerPixel, dst += 4) {
                dst[0] = src[2];
                dst[1] = src[1];
                dst[2] = src[0];
                dst[3] = 255;
            }
        }
        CVPixelBufferUnlockBaseAddress(pixel, 0);
        bool ok = [adapter appendPixelBuffer:pixel withPresentationTime:CMTimeMake(count++, fps)];
        CVPixelBufferRelease(pixel);
        check(ok);
    }
    void finish() {
        [writer endSessionAtSourceTime:CMTimeMake(count, fps)];
        [track markAsFinished];
        auto done = dispatch_semaphore_create(0);
        [writer finishWritingWithCompletionHandler:^{
          dispatch_semaphore_signal(done);
        }];
        dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
        check(writer.status == AVAssetWriterStatusCompleted);
        NSError *error = nil;
        NSFileManager *fm = NSFileManager.defaultManager;
        bool ok = [fm fileExistsAtPath:destination.path]
                      ? [fm replaceItemAtURL:destination
                               withItemAtURL:temp
                              backupItemName:nil
                                     options:0
                            resultingItemURL:nil
                                       error:&error]
                      : [fm moveItemAtURL:temp toURL:destination error:&error];
        if (!ok)
            throw std::runtime_error(error.localizedDescription.UTF8String);
        complete = true;
    }
};
