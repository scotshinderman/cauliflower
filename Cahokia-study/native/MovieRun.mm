#import "MovieRun.hpp"
#include <atomic>
#include <cmath>

@implementation MovieRun {
    BOOL _running;
    std::atomic_bool _cancelled;
    NSURL *_movie;
    NSString *_form;
}
- (instancetype)init {
    if (!(self = [super init]))
        return nil;
    _running = NO;
    _cancelled = false;
    return self;
}
- (BOOL)running {
    return _running;
}
- (void)cancel {
    _cancelled = true;
}
- (void)start:(NSString *)cloud
      preview:(HeroPreview *)preview
         shot:(cloud::Animation)shot
           to:(NSURL *)movie {
    if (_running)
        return;
    _running = YES;
    _cancelled = false;
    _movie = movie;
    _form = [NSTemporaryDirectory()
        stringByAppendingPathComponent:[@"cahokia-form-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:_form
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:&error])
        return [self finish:error.localizedDescription];
    self.progress(@"Preparing cloud…");
    [preview writeForm:cloud
                    to:_form
                  then:^(NSString *problem) {
                    if (self->_cancelled)
                        problem = @"Cancelled";
                    if (problem)
                        [self finish:problem];
                    else
                        [self render:shot];
                  }];
}
- (void)render:(cloud::Animation)shot {
    self.progress(@"Starting simulation…");
    std::string form = _form.fileSystemRepresentation, movie = _movie.fileSystemRepresentation;
    NSDate *start = [NSDate date];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      NSString *error = nil;
      @autoreleasepool {
          try {
              auto report = [&](int done, int total) {
                  double left = -start.timeIntervalSinceNow / done * (total - done);
                  NSString *time = left < 60 ? @"under a minute left"
                                             : [NSString stringWithFormat:@"%.0f min left", std::ceil(left / 60)];
                  NSString *text = done < 3 ? [NSString stringWithFormat:@"Movie %d/%d", done, total]
                                            : [NSString stringWithFormat:@"Movie %d/%d · %@", done, total, time];
                  dispatch_async(dispatch_get_main_queue(), ^{
                    if (self->_running && !self->_cancelled)
                        self.progress(text);
                  });
              };
              if (!cloud::animate(form, movie, shot, report, [self] { return self->_cancelled.load(); }))
                  error = @"Cancelled";
          } catch (const std::exception &e) {
              error = [NSString stringWithUTF8String:e.what()];
          }
      }
      dispatch_async(dispatch_get_main_queue(), ^{ [self finish:error]; });
    });
}
- (void)finish:(NSString *)error {
    [NSFileManager.defaultManager removeItemAtPath:_form error:nil];
    _running = NO;
    self.finished(_movie, error);
}
@end

@implementation MovieOptions {
    cloud::Animation _shot;
    NSPopUpButton *_length, *_quality;
}
- (instancetype)initWithShot:(cloud::Animation)shot {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, 420, 82)]))
        return nil;
    _shot = shot;
    _length = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(110, 44, 290, 28) pullsDown:NO];
    for (int seconds : {15, 30, 60}) {
        [_length addItemWithTitle:[NSString stringWithFormat:@"%d s of cloud motion · %.0f s movie", seconds,
                                                             double(seconds + 1) / cloud::Animation::rate]];
        _length.lastItem.tag = seconds;
    }
    [_length selectItemWithTag:shot.seconds];
    _quality = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(110, 10, 290, 28) pullsDown:NO];
    [_quality addItemWithTitle:@"Fast preview · 1280 × 800"];
    for (int samples : {16, 64, 128, 256}) {
        [_quality addItemWithTitle:[NSString stringWithFormat:@"Path trace %d spp · 960 × 600", samples]];
        _quality.lastItem.tag = samples;
    }
    // Follow the viewer. Its 8 and 32 samples round up, and its highest are too slow here.
    unsigned samples = shot.view.samples;
    [_quality selectItemWithTag:!samples ? 0 : samples <= 16 ? 16 : samples <= 64 ? 64 : samples <= 128 ? 128 : 256];
    NSArray *names = @[ @"Length", @"Quality" ];
    for (int i = 0; i < 2; i++) {
        auto label = [NSTextField labelWithString:names[i]];
        label.alignment = NSTextAlignmentRight;
        label.frame = NSMakeRect(20, 49 - 34 * i, 82, 20);
        [self addSubview:label];
    }
    _length.accessibilityLabel = names[0];
    _quality.accessibilityLabel = names[1];
    [self addSubview:_length];
    [self addSubview:_quality];
    return self;
}
- (cloud::Animation)shot {
    auto shot = _shot;
    shot.seconds = int(_length.selectedTag);
    shot.view.samples = unsigned(_quality.selectedTag);
    return shot;
}
@end
