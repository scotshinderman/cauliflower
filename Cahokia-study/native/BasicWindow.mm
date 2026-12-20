#import "BasicWindow.hpp"
#include "Basic.hpp"
#include <atomic>

@interface ComparisonView : NSView
@end
@implementation ComparisonView
- (BOOL)isFlipped {
    return YES;
}
- (void)drawRect:(NSRect)rect {
    [[NSColor colorWithSRGBRed:.091 green:.11 blue:.145 alpha:1] setFill];
    NSRectFill(rect);
}
@end

namespace {
NSImage *displayImage(const cloud::Image &img) {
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
    memcpy(rep.bitmapData, bytes.data(), bytes.size());
    auto image = [[NSImage alloc] initWithSize:rep.size];
    [image addRepresentation:rep];
    return image;
}
} // namespace
@implementation BasicWindow {
    NSWindow *_window;
    NSView *_root;
    NSSegmentedControl *_stage, *_view, *_input, *_seed;
    NSTextField *_left, *_right, *_stats, *_note, *_generationText, *_amplitudeText, *_elementText,
        *_radiusText;
    NSImageView *_houdini, *_native;
    NSSlider *_generations, *_amplitude, *_element, *_radius;
    NSButton *_reset;
    dispatch_queue_t _worker;
    std::atomic_uint64_t _revision;
    NSString *_test;
    int _step;
}
- (NSTextField *)label:(NSString *)string size:(int)size {
    auto l = [NSTextField labelWithString:string];
    l.font = [NSFont systemFontOfSize:size
                               weight:size > 14 ? NSFontWeightSemibold : NSFontWeightRegular];
    l.textColor = size > 14 ? NSColor.labelColor : NSColor.secondaryLabelColor;
    [_root addSubview:l];
    return l;
}
- (NSSegmentedControl *)segments:(NSArray *)items {
    auto c = [NSSegmentedControl segmentedControlWithLabels:items
                                               trackingMode:NSSegmentSwitchTrackingSelectOne
                                                     target:self
                                                     action:@selector(change:)];
    c.selectedSegment = 0;
    c.segmentDistribution = NSSegmentDistributionFillEqually;
    [_root addSubview:c];
    return c;
}
- (NSSlider *)slider:(double)lo max:(double)hi {
    auto s = [NSSlider sliderWithValue:lo
                              minValue:lo
                              maxValue:hi
                                target:self
                                action:@selector(change:)];
    s.continuous = NO;
    [_root addSubview:s];
    return s;
}
- (instancetype)initWithQueue:(dispatch_queue_t)queue {
    if (!(self = [super init]))
        return nil;
    _worker = queue;
    if (getenv("CAHOKIA_BASIC_TEST"))
        _test = @(getenv("CAHOKIA_BASIC_TEST"));
    auto screen = NSScreen.mainScreen.visibleFrame;
    auto rect =
        NSMakeRect(0, 0, MIN(1490, screen.size.width - 36), MIN(788, screen.size.height - 65));
    _window = [[NSWindow alloc]
        initWithContentRect:rect
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                            NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    _window.title = @"Cahokia    /    basic_billowy_cloud.hip    ·    Frame 1";
    _window.contentMinSize = NSMakeSize(1030, 570);
    _window.releasedWhenClosed = NO;
    _window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _root = [[ComparisonView alloc] initWithFrame:rect];
    _window.contentView = _root;
    _stage = [self
        segments:@[ @"1   Cloud Shape Generate", @"2   Mountain", @"3   VDB from Particles" ]];
    _view = [self segments:@[ @"Front", @"Top" ]];
    _input = [self segments:@[ @"Native chain", @"Same input" ]];
    _input.toolTip = @"Same input feeds the preceding Houdini output to the selected native node.";
    _seed = [self segments:@[ @"Fitted 14677", @"Seed 31" ]];
    _left = [self label:@"Houdini    /    captured geometry" size:17];
    _right = [self label:@"Native" size:17];
    _houdini = [NSImageView new];
    _native = [NSImageView new];
    for (NSImageView *v in @[ _houdini, _native ]) {
        v.imageScaling = NSImageScaleProportionallyUpOrDown;
        [_root addSubview:v];
    }
    _stats = [self label:@"" size:15];
    _stats.alignment = NSTextAlignmentCenter;
    _note = [self label:@"" size:13];
    _note.alignment = NSTextAlignmentCenter;
    _generations = [self slider:0 max:3];
    _generations.numberOfTickMarks = 4;
    _generations.allowsTickMarkValuesOnly = YES;
    _amplitude = [self slider:0 max:5];
    _element = [self slider:2 max:14];
    _radius = [self slider:.5 max:1.5];
    _generationText = [self label:@"" size:13];
    _amplitudeText = [self label:@"" size:13];
    _elementText = [self label:@"" size:13];
    _radiusText = [self label:@"" size:13];
    _reset = [NSButton buttonWithTitle:@"Reset" target:self action:@selector(reset:)];
    [_root addSubview:_reset];
    _window.delegate = self;
    [_window center];
    [self layout];
    [self defaults];
    return self;
}
- (void)defaults {
    _seed.selectedSegment = 0;
    _input.selectedSegment = 0;
    _generations.integerValue = 3;
    _amplitude.doubleValue = 3;
    _element.doubleValue = 7;
    _radius.doubleValue = 1;
}
- (void)reset:(id)sender {
    [self defaults];
    [self change:nil];
}
- (void)show {
    if (!_test)
        [_window makeKeyAndOrderFront:nil];
    [self change:nil];
}
- (void)windowWillClose:(NSNotification *)n {
    ++_revision;
}
- (void)windowDidResize:(NSNotification *)n {
    [self layout];
}
- (void)layout {
    CGFloat w = _root.bounds.size.width, h = _root.bounds.size.height, half = w / 2;
    _stage.frame = NSMakeRect(17, 15, MIN(w - 447, 732.), 32);
    _input.frame = NSMakeRect(w - 414, 16, 232, 30);
    _view.frame = NSMakeRect(w - 165, 16, 147, 30);
    _left.frame = NSMakeRect(22, 66, half - 40, 24);
    _right.frame = NSMakeRect(half + 8, 66, half - 36, 24);
    _houdini.frame = NSMakeRect(20, 97, half - 27, h - 287);
    _native.frame = NSMakeRect(half + 7, 97, half - 27, h - 287);
    _stats.frame = NSMakeRect(15, h - 180, w - 30, 25);
    _note.frame = NSMakeRect(15, h - 149, w - 30, 22);
    _seed.frame = NSMakeRect(18, h - 86, 196, 30);
    _reset.frame = NSMakeRect(w - 94, h - 86, 76, 30);
    CGFloat pitch = (w - 336) / 4;
    int i = 0;
    for (NSTextField *l in @[ _generationText, _amplitudeText, _elementText, _radiusText ])
        l.frame = NSMakeRect(232 + i++ * pitch, h - 102, pitch - 12, 21);
    i = 0;
    for (NSSlider *s in @[ _generations, _amplitude, _element, _radius ])
        s.frame = NSMakeRect(232 + i++ * pitch, h - 75, pitch - 19, 28);
}
- (void)change:(id)sender {
    int stage = int(_stage.selectedSegment);
    _input.enabled = stage > 0;
    if (stage == 0)
        _input.selectedSegment = 0;
    bool same = stage && _input.selectedSegment == 1, top = _view.selectedSegment == 1;
    _seed.enabled = _generations.enabled = !same;
    _amplitude.enabled = _element.enabled = stage > 0 && !(same && stage == 2);
    _radius.enabled = stage == 2;
    basic::Parameters p;
    p.seed = _seed.selectedSegment ? 31 : 14677;
    p.generations = int(_generations.integerValue);
    p.amplitude = _amplitude.floatValue;
    p.element = _element.floatValue;
    p.radiusScale = _radius.floatValue;
    _generationText.stringValue = [NSString stringWithFormat:@"Generations    %d", p.generations];
    _amplitudeText.stringValue = [NSString stringWithFormat:@"Amplitude    %.2f", p.amplitude];
    _elementText.stringValue = [NSString stringWithFormat:@"Element size    %.2f", p.element];
    _radiusText.stringValue = [NSString stringWithFormat:@"Radius scale    %.2f", p.radiusScale];
    _right.stringValue =
        same ? @"Native    /    Houdini input" : @"Native    /    procedural chain";
    _stats.stringValue = @"Computing comparison…";
    _note.stringValue = stage == 0   ? @"Two guides, primary scatter, secondary growth, reduction "
                                       @"and a flat base. The fitted seed was selected by silhouette."
                        : stage == 1 ? @"Eight-octave simplex terrain displaces X and Z. Turn on "
                                       @"Same input to isolate the noise difference."
                                     : @"OpenVDB fog    ·    0.05 voxel size    ·    Overlap is "
                                       @"summed minimum density divided by summed maximum density.";
    _houdini.image = nil;
    _native.image = nil;
    auto ticket = ++_revision;
    // Use the same serial queue as the assembly viewer. Retain only two
    // display images when the comparison finishes, never three density grids.
    dispatch_async(_worker, ^{
      @autoreleasepool {
          if (ticket != self->_revision)
              return;
          try {
              cloud::Renderer gpu(NSBundle.mainBundle.resourcePath.fileSystemRepresentation);
              auto folder = [@"~/Downloads/Cahokia-study/Basic" stringByExpandingTildeInPath];
              auto pair = std::make_shared<basic::Pair>(
                  basic::compare(stage, same, top, p, folder.fileSystemRepresentation, gpu));
              dispatch_async(dispatch_get_main_queue(), ^{
                if (ticket != self->_revision)
                    return;
                self->_houdini.image = displayImage(pair->reference);
                self->_native.image = displayImage(pair->native);
                self->_stats.stringValue = @(pair->stats.c_str());
                if (self->_test)
                    [self smoke];
              });
          } catch (const std::exception &e) {
              NSString *error = @(e.what());
              dispatch_async(dispatch_get_main_queue(), ^{
                if (ticket == self->_revision)
                    self->_stats.stringValue = error;
                if (self->_test) {
                    NSLog(@"%@", error);
                    exit(1);
                }
              });
          }
      }
    });
}
- (void)smoke {
    auto rep = [_root bitmapImageRepForCachingDisplayInRect:_root.bounds];
    [_root cacheDisplayInRect:_root.bounds toBitmapImageRep:rep];
    NSString *file =
        [_test stringByAppendingPathComponent:[NSString stringWithFormat:@"step%d.png", _step]];
    if (![[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file
                                                                                 atomically:YES])
        exit(2);
    NSLog(@"%d %@", _step, _stats.stringValue);
    switch (_step++) {
    case 0:
        _stage.selectedSegment = 1;
        break;
    case 1:
        _stage.selectedSegment = 2;
        break;
    case 2:
        _input.selectedSegment = 1;
        _stage.selectedSegment = 1;
        break;
    case 3:
        _stage.selectedSegment = 2;
        break;
    case 4:
        _view.selectedSegment = 1;
        _stage.selectedSegment = 0;
        _seed.selectedSegment = 1;
        break;
    default:
        [NSApp terminate:nil];
        return;
    }
    [self change:nil];
}
@end
