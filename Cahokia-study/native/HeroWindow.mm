#import "HeroWindow.hpp"
#include "HeroVolume.hpp"
#import "SeedRun.hpp"
#include <algorithm>
#include <atomic>
#include <cmath>

@interface HeroCanvas : NSImageView
@property(nonatomic, copy) void (^moveCamera)(CGFloat, CGFloat, BOOL);
@property(nonatomic, copy) void (^zoomCamera)(CGFloat);
@end
@implementation HeroCanvas {
    NSPoint _prev;
    BOOL _pan;
}
- (BOOL)acceptsFirstResponder {
    return YES;
}
- (void)resetCursorRects {
    [self addCursorRect:self.bounds cursor:NSCursor.openHandCursor];
}
- (void)mouseDown:(NSEvent *)e {
    _prev = e.locationInWindow;
    _pan = e.buttonNumber != 0 || (e.modifierFlags & NSEventModifierFlagShift);
    [NSCursor.closedHandCursor push];
}
- (void)mouseDragged:(NSEvent *)e {
    auto now = e.locationInWindow;
    CGFloat w = MIN(self.bounds.size.width, self.bounds.size.height * 1.6);
    if (w > 0)
        self.moveCamera((now.x - _prev.x) / w, (now.y - _prev.y) / (.625 * w), _pan);
    _prev = now;
}
- (void)mouseUp:(NSEvent *)e {
    [NSCursor pop];
}
- (void)rightMouseDown:(NSEvent *)e {
    [self mouseDown:e];
}
- (void)rightMouseDragged:(NSEvent *)e {
    [self mouseDragged:e];
}
- (void)rightMouseUp:(NSEvent *)e {
    [self mouseUp:e];
}
- (void)scrollWheel:(NSEvent *)e {
    self.zoomCamera(std::exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? .008 : .09)));
}
- (void)magnifyWithEvent:(NSEvent *)e {
    self.zoomCamera(MAX(.25, 1 + e.magnification));
}
@end

@implementation HeroPreview {
    HeroCanvas *_canvas;
    NSTextField *_status;
    dispatch_queue_t _queue;
    std::unique_ptr<cloud::Renderer> _gpu;
    std::atomic_uint64_t _ticket;
    cloud::View _view;
    BOOL _testing;
    NSString *_path;
    // The serial worker owns the uploaded path and its grid metadata.
    __weak HeroPreview *_follower;
    NSString *_resident;
    NSArray *_attributes;
}
- (instancetype)initWithQueue:(dispatch_queue_t)queue
                       status:(NSTextField *)status
                      testing:(BOOL)testing {
    if (!(self = [super init]))
        return nil;
    _queue = queue;
    _status = status;
    _testing = testing;
    _canvas = [HeroCanvas new];
    __weak HeroPreview *weak = self;
    _canvas.moveCamera = ^(CGFloat x, CGFloat y, BOOL pan) {
      [weak moveX:x y:y pan:pan];
    };
    _canvas.zoomCamera = ^(CGFloat factor) {
      [weak zoom:factor];
    };
    return self;
}
- (NSImageView *)canvas {
    return _canvas;
}
- (void)linkCameraTo:(HeroPreview *)follower {
    _follower = follower;
    // Input on either pane goes through one camera to avoid accumulated drift.
    __weak HeroPreview *leader = self;
    __weak HeroPreview *weak = follower;
    follower->_canvas.moveCamera = ^(CGFloat x, CGFloat y, BOOL pan) {
      HeroPreview *peer = weak;
      if (peer && peer->_path)
          [leader moveX:x y:y pan:pan];
    };
    follower->_canvas.zoomCamera = ^(CGFloat factor) {
      HeroPreview *peer = weak;
      if (peer && peer->_path)
          [leader zoom:factor];
    };
    [follower syncCamera:_view];
}
- (void)syncCamera:(const cloud::View &)view {
    if (_view.yaw == view.yaw && _view.pitch == view.pitch && _view.zoom == view.zoom &&
        _view.panX == view.panX && _view.panY == view.panY)
        return;
    _view.yaw = view.yaw;
    _view.pitch = view.pitch;
    _view.zoom = view.zoom;
    _view.panX = view.panX;
    _view.panY = view.panY;
    if (_path && _view.slice < 0)
        [self redraw];
}
- (void)display:(NSString *)path slice:(BOOL)slice {
    float depth = slice ? .5f : -1.f;
    if ([path isEqual:_path] && depth == _view.slice)
        return;
    _path = [path copy];
    _view.slice = depth;
    _canvas.image = nil;
    [self redraw];
}
- (void)reset:(id)sender {
    auto depth = _view.slice;
    _view = cloud::View{};
    _view.slice = depth;
    [self redraw];
}
- (void)moveX:(CGFloat)x y:(CGFloat)y pan:(BOOL)pan {
    if (!_path || _view.slice >= 0)
        return;
    if (pan) {
        _view.panX += x;
        _view.panY += y;
    } else {
        _view.yaw -= x * 4.8;
        _view.pitch = std::clamp(float(_view.pitch - y * 3), -1.55f, 1.55f);
    }
    [self redraw];
}
- (void)zoom:(CGFloat)factor {
    if (!_path || _view.slice >= 0)
        return;
    _view.zoom = std::clamp(float(_view.zoom * factor), .3f, 8.f);
    [self redraw];
}
- (void)stop {
    _path = nil;
    ++_ticket;
    _canvas.image = nil;
    dispatch_async(_queue, ^{
      self->_gpu.reset();
      self->_resident = nil;
      self->_attributes = nil;
    });
}
- (void)redraw {
    [_follower syncCamera:_view];
    if (!_path)
        return;
    uint64_t token = ++_ticket;
    _status.stringValue = [NSString stringWithFormat:@"%.0f%%   ·   Rendering…", 100 * _view.zoom];
    if (!_testing)
        [self render:token draft:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, _testing ? 0 : 200 * NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{
                     if (token == self->_ticket)
                         [self render:token draft:NO];
                   });
}
- (void)render:(uint64_t)token draft:(BOOL)draft {
    NSString *path = _path;

    if (path == nil)
        return;

    cloud::View snapshot = _view;
    snapshot.width = draft ? 320 : 1296;
    snapshot.draft = draft;
    // Drop queued stale frames. Let an in-flight small preview finish while
    // dragging, but interrupt full renders between Metal submissions.
    dispatch_async(_queue, ^{
      @autoreleasepool {
          if (self->_ticket != token)
              return;
          try {
              if (!self->_gpu)
                  self->_gpu = std::make_unique<cloud::Renderer>(
                      NSBundle.mainBundle.resourcePath.fileSystemRepresentation);
              if (![path isEqual:self->_resident]) {
                  cloud::GridInfo info;
                  auto volume = cloud::heroVolume(path.fileSystemRepresentation, &info);
                  self->_resident = nil;
                  self->_gpu->upload(std::move(volume));
                  auto rows = [NSMutableArray array];
                  for (auto &[key, value] : info)
                      [rows addObject:@[
                          [NSString stringWithUTF8String:key.c_str()],
                          [NSString stringWithUTF8String:value.c_str()]
                      ]];
                  self->_attributes = rows;
                  self->_resident = path;
                  if (token != self->_ticket)
                      return;
              }
              NSArray *rows = self->_attributes;
              cloud::View camera = snapshot;
              if (!draft)
                  camera.cancelled = [self, token] { return token != self->_ticket; };
              auto img = self->_gpu->draw(camera);
              if (img.pixels.empty())
                  return;
              auto rgb = img.rgb();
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
                  throw std::runtime_error("Image allocation failed");
              memcpy(rep.bitmapData, rgb.data(), rgb.size());
              dispatch_async(dispatch_get_main_queue(), ^{
                if (token != self->_ticket &&
                    (!draft || ![path isEqual:self->_path] || snapshot.slice != self->_view.slice))
                    return;
                auto picture = [[NSImage alloc] initWithSize:rep.size];
                [picture addRepresentation:rep];
                self->_canvas.image = picture;
                if (!draft) {
                    self->_status.stringValue =
                        [NSString stringWithFormat:@"%.0f%%   ·   Metal", 100 * snapshot.zoom];
                    if (self.completed)
                        self.completed(rep, rows, path);
                }
              });
          } catch (const std::exception &e) {
              auto error = [NSString stringWithUTF8String:e.what()];
              dispatch_async(dispatch_get_main_queue(), ^{
                if (token != self->_ticket)
                    return;
                self->_status.stringValue = @"Unable to render";
                self->_status.toolTip = error;
                NSLog(@"%@", error);
                self->_path = nil;
                if (self.failed)
                    self.failed(error);
              });
          }
      }
    });
}
@end

@implementation HeroWindow {
    NSWindow *_window;
    HeroPreview *_preview;
    NSTextField *_status;
    BOOL _testing;
    int _step;
}
- (instancetype)initWithQueue:(dispatch_queue_t)queue {
    if (!(self = [super init]))
        return nil;
    _status = [NSTextField labelWithString:@""];
    _preview = [[HeroPreview alloc] initWithQueue:queue
                                           status:_status
                                          testing:getenv("CAHOKIA_HERO_TEST") != nullptr];
    _testing = getenv("CAHOKIA_HERO_TEST") != nullptr;
    auto screen = NSScreen.mainScreen.visibleFrame;
    CGFloat w = MIN(1250., MIN(screen.size.width - 60, (screen.size.height - 140) * 1.6));
    CGFloat h = round(w * .625) + 48;
    _window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, w, h)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                            NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    _window.releasedWhenClosed = NO;
    _window.delegate = self;
    _window.title = @"Cahokia  /  HERO_CLOUD";
    _window.minSize = NSMakeSize(760, 460);
    _window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _window.backgroundColor = [NSColor colorWithSRGBRed:.064 green:.08 blue:.11 alpha:1];
    [_window center];
    auto root = _window.contentView;
    auto _canvas = _preview.canvas;
    _canvas.frame = NSMakeRect(0, 48, w, h - 48);
    _canvas.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _canvas.imageScaling = NSImageScaleProportionallyUpOrDown;
    [root addSubview:_canvas];
    __weak HeroWindow *weak = self;
    if (_testing) {
        _preview.completed = ^(NSBitmapImageRep *rep, NSArray *, NSString *) {
          [weak check:rep];
        };
        _preview.failed = ^(NSString *) {
          exit(2);
        };
    }
    auto hint = [NSTextField
        labelWithString:@"Drag to orbit    ·    Shift-drag to pan    ·    Scroll or pinch to zoom"];
    hint.frame = NSMakeRect(16, 14, 420, 20);
    hint.font = [NSFont systemFontOfSize:12];
    hint.textColor = NSColor.secondaryLabelColor;
    [root addSubview:hint];
    _status.frame = NSMakeRect(440, 14, w - 550, 20);
    _status.alignment = NSTextAlignmentRight;
    _status.autoresizingMask = NSViewWidthSizable;
    _status.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
    [root addSubview:_status];
    auto reset = [NSButton buttonWithTitle:@"Reset" target:_preview action:@selector(reset:)];
    reset.frame = NSMakeRect(w - 100, 9, 88, 30);
    reset.autoresizingMask = NSViewMinXMargin;
    reset.keyEquivalent = @"0";
    reset.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    [root addSubview:reset];
    return self;
}
- (void)showPath:(NSString *)path {
    if (!path) {
        NSString *seed = _testing ? @"42" : SeedRun.defaultSeed;
        NSString *root = [SeedRun ready:seed] ? [SeedRun rootForSeed:seed] : SeedRun.study;
        path = [root stringByAppendingPathComponent:@"hero/chain/HERO_CLOUD.vdb"];
    }
    NSString *parent = path.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent
                           .stringByDeletingLastPathComponent;
    NSString *version =
        [parent isEqual:SeedRun.study]
            ? @"Houdini tables"
            : [@"Seed " stringByAppendingString:parent.stringByDeletingLastPathComponent
                                                    .lastPathComponent];
    _window.title = [@"Cahokia  /  HERO_CLOUD  /  " stringByAppendingString:version];
    if (!_testing) {
        [_window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
    }
    [_preview display:path slice:NO];
}
- (void)windowWillClose:(NSNotification *)n {
    [_preview stop];
}
- (void)check:(NSBitmapImageRep *)rep {
    auto dir = [NSString stringWithUTF8String:getenv("CAHOKIA_HERO_TEST")];
    NSString *name = @[ @"front.png", @"orbit.png", @"pan.png", @"zoom.png", @"reset.png" ][_step];
    if (![[rep representationUsingType:NSBitmapImageFileTypePNG
                            properties:@{}] writeToFile:[dir stringByAppendingPathComponent:name]
                                             atomically:YES])
        exit(3);
    switch (_step++) {
    case 0:
        ((HeroCanvas *)_preview.canvas).moveCamera(-.16, -.07, NO);
        break;
    case 1:
        ((HeroCanvas *)_preview.canvas).moveCamera(.08, -.04, YES);
        break;
    case 2:
        ((HeroCanvas *)_preview.canvas).zoomCamera(1.6);
        break;
    case 3:
        [_preview reset:nil];
        break;
    default:
        [NSApp terminate:nil];
    }
}
@end
