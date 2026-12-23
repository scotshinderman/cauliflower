#import "HeroWindow.hpp"
#include "Bitmap.hpp"
#include "HeroVolume.hpp"
#ifdef CAHOKIA_GRAPH_SPARSE
#include "Sparse.hpp"
#endif
#import "SeedRun.hpp"
#include <algorithm>
#include <atomic>
#include <cmath>

namespace {
float linearFromSRGB(float value) {
    return value <= .04045f ? value / 12.92f : std::pow((value + .055f) / 1.055f, 2.4f);
}
float sRGBFromLinear(float value) {
    return value <= .0031308f ? 12.92f * value : 1.055f * std::pow(value, 1 / 2.4f) - .055f;
}
} // namespace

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
    NSButton *_trace;
    NSPopUpButton *_samples;
    NSPopover *_tonePanel, *_lightingPanel;
    NSSlider *_exposure, *_filmic;
    NSTextField *_evLabel, *_filmLabel;
    NSSlider *_sunAzimuth, *_sunElevation;
    NSTextField *_sunAzimuthLabel, *_sunElevationLabel;
    NSColorWell *_sunColor;
    float _ev, _amount;
    // Main thread only. Keep HDR data so adjusting exposure recovers highlights.
    std::shared_ptr<const cloud::Image> _linear;
    NSTextField *_status;
    dispatch_queue_t _queue;
    std::unique_ptr<cloud::Renderer> _gpu;
#ifdef CAHOKIA_GRAPH_SPARSE
    // Both panes have the same serial worker. A point selection may release
    // a renderer without invalidating its recipe's stage cache.
    std::shared_ptr<cloud::SparseCache> _graph;
#endif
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
#ifdef CAHOKIA_GRAPH_SPARSE
    _graph=std::make_shared<cloud::SparseCache>();
#endif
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
- (NSView *)traceControls {
    NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 252, 28)];
    _trace = [NSButton checkboxWithTitle:@"Path trace" target:self action:@selector(traceChanged:)];
    _trace.frame = NSMakeRect(0, 3, 100, 22);
    _trace.toolTip = @"Trace sunlight in the active volume. Uncheck to cancel and restore the preview.";
    _samples = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(99, 0, 81, 28) pullsDown:NO];
    for (NSNumber *n in @[@8,@32,@64,@128,@256,@512,@1024]) {
        [_samples addItemWithTitle:[NSString stringWithFormat:@"%@ spp",n]];
        _samples.lastItem.tag = n.integerValue;
    }
    [_samples selectItemWithTag:64];
    _samples.target = self;
    _samples.action = @selector(traceChanged:);
    _samples.toolTip = @"Samples per pixel. Higher counts reduce grain and take longer.";
    auto light = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"sun.max"
                      accessibilityDescription:@"Sun direction and color"]
                      target:self action:@selector(showLighting:)];
    light.frame = NSMakeRect(181, 0, 30, 28);
    light.toolTip = @"Sun direction and color";
    auto tone = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"circle.lefthalf.filled"
                      accessibilityDescription:@"Exposure and filmic highlights"]
                      target:self action:@selector(showTone:)];
    tone.frame = NSMakeRect(221, 0, 30, 28);
    tone.toolTip = @"Exposure and filmic highlights";
    [box addSubview:light];
    [box addSubview:tone];
    [box addSubview:_trace];
    [box addSubview:_samples];
    return box;
}
- (void)updateLightingControls {
    if (!_sunAzimuth)
        return;
    const auto &d = _view.sunDirection;
    _sunAzimuth.doubleValue = std::atan2(d[2], d[0]) * 180 / M_PI;
    _sunElevation.doubleValue = std::atan2(d[1], std::hypot(d[0], d[2])) * 180 / M_PI;
    _sunColor.color = [NSColor colorWithSRGBRed:sRGBFromLinear(_view.sunColor[0])
                                          green:sRGBFromLinear(_view.sunColor[1])
                                           blue:sRGBFromLinear(_view.sunColor[2])
                                          alpha:1];
    [self updateLightingLabels];
}
- (void)updateLightingLabels {
    _sunAzimuthLabel.stringValue =
        [NSString stringWithFormat:@"Azimuth    %+.0f°", _sunAzimuth.doubleValue];
    _sunElevationLabel.stringValue =
        [NSString stringWithFormat:@"Elevation    %.0f°", _sunElevation.doubleValue];
}
- (void)prepareLightingControls {
    if (_lightingPanel)
        return;
    _lightingPanel = [NSPopover new];
    _lightingPanel.behavior = NSPopoverBehaviorTransient;
    auto controller = [NSViewController new];
    auto panel = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 292, 244)];
    _sunAzimuthLabel = [NSTextField labelWithString:@""];
    _sunElevationLabel = [NSTextField labelWithString:@""];
    _sunAzimuthLabel.frame = NSMakeRect(16, 209, 260, 19);
    _sunElevationLabel.frame = NSMakeRect(16, 151, 260, 19);
    _sunAzimuth = [NSSlider sliderWithValue:0
                                  minValue:-180
                                  maxValue:180
                                    target:self
                                    action:@selector(lightingChanged:)];
    _sunElevation = [NSSlider sliderWithValue:0
                                     minValue:0
                                     maxValue:90
                                       target:self
                                       action:@selector(lightingChanged:)];
    _sunAzimuth.frame = NSMakeRect(16, 179, 260, 22);
    _sunElevation.frame = NSMakeRect(16, 121, 260, 22);
    _sunAzimuth.continuous = _sunElevation.continuous = NO;
    _sunAzimuth.accessibilityLabel = @"Sun azimuth";
    _sunElevation.accessibilityLabel = @"Sun elevation";
    auto colorLabel = [NSTextField labelWithString:@"Sun color"];
    colorLabel.frame = NSMakeRect(16, 72, 120, 20);
    _sunColor = [NSColorWell new];
    _sunColor.frame = NSMakeRect(222, 65, 54, 30);
    _sunColor.color = NSColor.whiteColor;
    _sunColor.target = self;
    _sunColor.action = @selector(lightingChanged:);
    _sunColor.accessibilityLabel = @"Sun color";
    auto reset = [NSButton buttonWithTitle:@"Reset lighting"
                                    target:self
                                    action:@selector(resetLighting:)];
    reset.frame = NSMakeRect(16, 14, 128, 30);
    for (NSView *item in @[
             _sunAzimuthLabel, _sunElevationLabel, _sunAzimuth, _sunElevation, colorLabel, _sunColor,
             reset
         ])
        [panel addSubview:item];
    controller.view = panel;
    _lightingPanel.contentViewController = controller;
    [self updateLightingControls];
}
- (void)showLighting:(NSButton *)sender {
    [self prepareLightingControls];
    [_lightingPanel showRelativeToRect:sender.bounds
                                ofView:sender
                         preferredEdge:NSRectEdgeMinY];
}
- (void)lightingChanged:(id)sender {
    NSColor *rgb = [_sunColor.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (!rgb) {
        _status.stringValue = @"Unable to read the selected sun color";
        return;
    }
    double azimuth = _sunAzimuth.doubleValue * M_PI / 180;
    double elevation = _sunElevation.doubleValue * M_PI / 180;
    double horizontal = std::cos(elevation);
    _view.sunDirection = {float(horizontal * std::cos(azimuth)), float(std::sin(elevation)),
                          float(horizontal * std::sin(azimuth))};
    _view.sunColor = {linearFromSRGB(float(rgb.redComponent)), linearFromSRGB(float(rgb.greenComponent)),
                      linearFromSRGB(float(rgb.blueComponent))};
    [self updateLightingLabels];
    [_follower syncView:_view];
    if (_path && _view.slice < 0)
        [self redraw];
}
- (void)resetLighting:(id)sender {
    const cloud::View defaults;
    _view.sunDirection = defaults.sunDirection;
    _view.sunColor = defaults.sunColor;
    [self updateLightingControls];
    [_follower syncView:_view];
    if (_path && _view.slice < 0)
        [self redraw];
}
- (void)prepareToneControls {
    if (!_tonePanel) {
        _tonePanel = [NSPopover new];
        _tonePanel.behavior = NSPopoverBehaviorTransient;
        auto controller = [NSViewController new];
        auto panel = [[NSView alloc] initWithFrame:NSMakeRect(0,0,272,174)];
        _evLabel = [NSTextField labelWithString:@""];
        _filmLabel = [NSTextField labelWithString:@""];
        _evLabel.frame = NSMakeRect(16,139,240,20);
        _filmLabel.frame = NSMakeRect(16,83,240,20);
        _exposure = [NSSlider sliderWithValue:0 minValue:-4 maxValue:4 target:self action:@selector(toneChanged:)];
        _filmic = [NSSlider sliderWithValue:0 minValue:0 maxValue:1 target:self action:@selector(toneChanged:)];
        _exposure.frame = NSMakeRect(16,114,240,22);
        _filmic.frame = NSMakeRect(16,58,240,22);
        _exposure.continuous = _filmic.continuous = YES;
        _exposure.accessibilityLabel = @"Exposure in stops";
        _filmic.toolTip = @"Compress tones above middle gray and recover bright cloud detail.";
        _filmic.accessibilityLabel = @"Filmic highlight compression";
        auto reset = [NSButton buttonWithTitle:@"Reset display" target:self action:@selector(resetTone:)];
        reset.frame = NSMakeRect(126,12,132,30);
        for (NSView *item in @[_evLabel,_filmLabel,_exposure,_filmic,reset]) [panel addSubview:item];
        controller.view = panel;
        _tonePanel.contentViewController = controller;
        [self toneChanged:nil];
    }
}
- (void)showTone:(NSButton *)sender {
    [self prepareToneControls];
    [_tonePanel showRelativeToRect:sender.bounds ofView:sender preferredEdge:NSRectEdgeMinY];
}
- (void)resetTone:(id)sender {
    _exposure.floatValue = _filmic.floatValue = 0;
    [self toneChanged:nil];
}
- (NSBitmapImageRep *)presentLinear {
    if (!_linear) return nil;
    const auto &img = *_linear;
    bool slice = _view.slice >= 0;
    auto rgb = img.displayRgb(slice ? 0 : _ev, slice ? 0 : _amount);
    auto rep = cloud::ui::bitmap(img.width, img.height, rgb);
    if (!rep) return nil;
    _canvas.image = cloud::ui::picture(rep);
    return rep;
}
- (void)applyExposure:(float)ev filmic:(float)amount {
    _ev = ev;
    _amount = amount;
    if (_view.slice < 0) [self presentLinear];
}
- (void)toneChanged:(id)sender {
    float ev = _exposure.floatValue, amount = _filmic.floatValue;
    _evLabel.stringValue = [NSString stringWithFormat:@"Exposure    %+.2f EV",ev];
    _filmLabel.stringValue = [NSString stringWithFormat:@"Filmic highlights    %.0f%%",100*amount];
    [self applyExposure:ev filmic:amount];
    [_follower applyExposure:ev filmic:amount];
}
// Drive the actual slider action in the offscreen viewer regression test.
- (void)testFilmic:(float)value {
    [self prepareToneControls];
    _filmic.floatValue = value;
    [_filmic sendAction:_filmic.action to:_filmic.target];
}
- (void)setTraceSamples:(unsigned)samples {
    _trace.state = samples ? NSControlStateValueOn : NSControlStateValueOff;
    if (samples) [_samples selectItemWithTag:samples];
    [self traceChanged:nil];
}
- (void)traceChanged:(id)sender {
    unsigned samples = _trace.state ? unsigned(_samples.selectedTag) : 0;
    if (_view.samples == samples) return;
    _view.samples = samples;
    if (_path && _view.slice < 0) [self redraw];
}
- (void)linkCameraTo:(HeroPreview *)follower {
    _follower = follower;
#ifdef CAHOKIA_GRAPH_SPARSE
    follower->_graph=_graph;
#endif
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
    [follower syncView:_view];
}
- (void)syncView:(const cloud::View &)view {
    if (_view.yaw == view.yaw && _view.pitch == view.pitch && _view.zoom == view.zoom &&
        _view.panX == view.panX && _view.panY == view.panY &&
        _view.sunDirection == view.sunDirection && _view.sunColor == view.sunColor)
        return;
    _view.yaw = view.yaw;
    _view.pitch = view.pitch;
    _view.zoom = view.zoom;
    _view.panX = view.panX;
    _view.panY = view.panY;
    _view.sunDirection = view.sunDirection;
    _view.sunColor = view.sunColor;
    if (_path && _view.slice < 0)
        [self redraw];
}
- (void)display:(NSString *)path slice:(BOOL)slice {
    float depth = slice ? .5f : -1.f;
    if ([path isEqual:_path] && depth == _view.slice)
        return;
    _path = [path copy];
    _view.slice = depth;
    _linear.reset();
    _canvas.image = nil;
    [self redraw];
}
- (void)reset:(id)sender {
    auto depth = _view.slice;
    auto samples = _view.samples;
    _view = cloud::View{};
    _view.slice = depth;
    _view.samples = samples;
    [self updateLightingControls];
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
- (cloud::Animation)shot {
    cloud::Animation shot{_view, _ev, _amount, cloud::Animation::longest};
    shot.view.slice = -1;
    return shot;
}
- (void)writeForm:(NSString *)path to:(NSString *)folder then:(void (^)(NSString *))done {
    dispatch_async(_queue, ^{
      NSString *error = nil;
      @autoreleasepool {
          try {
              if ([self usesGraph:path]) {
                  cloud::GridInfo info;
                  cloud::writeForm(cloud::graphVolume(*self->_graph, path.fileSystemRepresentation, info,
                                                      [] { return false; }),
                                   folder.fileSystemRepresentation);
              } else
                  cloud::writeForm(cloud::heroVolume(path.fileSystemRepresentation),
                                   folder.fileSystemRepresentation);
          } catch (const std::exception &e) {
              error = [NSString stringWithUTF8String:e.what()];
          }
          self->_graph->current.reset();
      }
      dispatch_async(dispatch_get_main_queue(), ^{ done(error); });
    });
}
// Generated runs come from the GPU stage graph. Others are saved volumes.
- (BOOL)usesGraph:(NSString *)path {
    return SeedRun.sparse && ([path hasPrefix:[SeedRun.study stringByAppendingString:@"/sparse/"]] ||
                              [path hasPrefix:[SeedRun.study stringByAppendingString:@"/native/"]]);
}
- (void)purgeStages {
#ifdef CAHOKIA_GRAPH_SPARSE
    // The active renderer retains its bound texture across a pressure purge.
    dispatch_async(_queue, ^{ self->_graph->current.reset(); });
#endif
}
- (void)stop {
    _path = nil;
    ++_ticket;
    _linear.reset();
    _canvas.image = nil;
    dispatch_async(_queue, ^{
      self->_gpu.reset();
      self->_resident = nil;
      self->_attributes = nil;
    });
}
- (void)redraw {
    [_follower syncView:_view];
    if (!_path)
        return;
    uint64_t token = ++_ticket;
    _status.stringValue = [NSString stringWithFormat:@"%.0f%%   ·   Rendering…", 100 * _view.zoom];
    if (!_testing)
        [self render:token draft:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, _testing ? 0 : (_view.samples ? 350 : 200) * NSEC_PER_MSEC),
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
    bool trace = !draft && snapshot.slice < 0 && snapshot.samples;
    snapshot.width = draft ? 320 : (trace ? 512 : 1296);
    snapshot.draft = draft;
    // Drop queued stale frames. Let an in-flight small preview finish while
    // dragging, but interrupt full renders between Metal submissions.
    dispatch_async(_queue, ^{
      @autoreleasepool {
          if (self->_ticket != token)
              return;
          try {
              if (!self->_gpu)
                  self->_gpu = std::make_unique<cloud::Renderer>();
              if (![path isEqual:self->_resident]) {
                  cloud::GridInfo info;
                  self->_resident = nil;
#ifdef CAHOKIA_GRAPH_SPARSE
                  if ([self usesGraph:path]) {
                      auto stage=cloud::graphVolume(*self->_graph,path.fileSystemRepresentation,info,
                          [self,token]{ return token!=self->_ticket; });
                      if (!stage.atlas) return;
                      self->_gpu->bindSparse(stage);
                  } else
#endif
                  {
                      auto volume = cloud::heroVolume(path.fileSystemRepresentation, &info);
                      self->_gpu->upload(std::move(volume));
                  }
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
              auto publish = [=](unsigned done, const cloud::Image &img) {
                  @autoreleasepool {
                  if (token != self->_ticket && !draft) return;
                  if (img.pixels.empty())
                      return;
                  auto frame = std::make_shared<const cloud::Image>(img);
                  dispatch_async(dispatch_get_main_queue(), ^{
                    if (token != self->_ticket &&
                        (!draft || ![path isEqual:self->_path] || snapshot.slice != self->_view.slice))
                        return;
                    self->_linear = frame;
                    NSBitmapImageRep *rep = nil;
                    try { rep = [self presentLinear]; }
                    catch (const std::exception &err) { NSLog(@"Display failed: %s",err.what()); }
                    if (!rep) {
                        self->_linear.reset();
                        self->_status.stringValue = @"Unable to display image";
                        return;
                    }
                    if (!draft) {
                        self->_status.stringValue = trace ?
                            [NSString stringWithFormat:@"%.0f%%   ·   Path trace   %u / %u spp",
                                100 * snapshot.zoom,done,snapshot.samples] :
                            [NSString stringWithFormat:@"%.0f%%   ·   Metal", 100 * snapshot.zoom];
                        if (self.completed && (!trace || done == snapshot.samples))
                            self.completed(rep, rows, path);
                    }
                  });
                  }
              };
              if (trace)
                  self->_gpu->trace(camera, publish);
              else
                  publish(0, self->_gpu->draw(camera));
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
    auto controls = [_preview traceControls];
    controls.frame = NSMakeRect(16, 10, 252, 28);
    [root addSubview:controls];
    hint.stringValue = @"Drag to orbit · Shift-drag to pan";
    hint.frame = NSMakeRect(276, 14, 194, 20);
    hint.font = [NSFont systemFontOfSize:12];
    hint.textColor = NSColor.secondaryLabelColor;
    [root addSubview:hint];
    _status.frame = NSMakeRect(471, 14, w - 581, 20);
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
        NSString *testKey = NSProcessInfo.processInfo.environment[@"CAHOKIA_HERO_TEST_KEY"];
        NSString *run = _testing ? (testKey ?: @"42") : SeedRun.defaultRun;
        NSString *root = [SeedRun ready:run] ? [SeedRun rootForRun:run] : SeedRun.study;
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
    [_preview purgeStages];
}
- (void)check:(NSBitmapImageRep *)rep {
    auto dir = [NSString stringWithUTF8String:getenv("CAHOKIA_HERO_TEST")];
    NSString *name = @[ @"front.png", @"orbit.png", @"pan.png", @"zoom.png", @"reset.png" ][_step];
    if (!cloud::ui::writePNG(rep, [dir stringByAppendingPathComponent:name]))
        exit(3);
    switch (_step++) {
    case 0: {
        // Tone changes reuse the completed frame and reset byte-for-byte.
        for (int percent : {50, 100}) {
            [_preview testFilmic:percent / 100.f];
            NSBitmapImageRep *graded = (NSBitmapImageRep *)_preview.canvas.image.representations.firstObject;
            auto filename = [NSString stringWithFormat:@"filmic-%d.png", percent];
            if (!cloud::ui::writePNG(graded, [dir stringByAppendingPathComponent:filename])) exit(3);
        }
        auto altered = _preview.canvas.image.TIFFRepresentation;
        [_preview resetTone:nil];
        if ([altered isEqual:_preview.canvas.image.TIFFRepresentation]) exit(4);
        ((HeroCanvas *)_preview.canvas).moveCamera(-.16, -.07, NO);
        break;
    }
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
