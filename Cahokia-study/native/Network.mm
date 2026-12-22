#import "Network.hpp"
#include "Basic.hpp"
#import "HeroWindow.hpp"
#include "NetworkVolume.hpp"
#import "SeedRun.hpp"
#include <algorithm>

// The inventory owns the links, port order and layout. The Disney source is
// a viewer reference and is deliberately outside the 28 SOPs.
static NSColor *color(double r, double g, double b) {
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1];
}
static NSColor *teal() { return color(.32, .86, .77); }
static NSColor *amber() { return color(1, .73, .43); }
static NSRect nodeBox(NSDictionary *n) {
    NSArray<NSNumber *> *at = n[@"at"];
    return NSMakeRect(14 + at[0].intValue * 213, 14 + at[1].intValue * 61, 181, 37);
}
@interface NetworkCanvas : NSView
@property(nonatomic, copy) NSArray<NSDictionary *> *nodes;
@property(nonatomic, copy) void (^choose)(NSInteger);
@property(nonatomic) NSInteger selected;
@property(nonatomic) BOOL disney;
@property(nonatomic, copy) void (^showDisney)(void);
- (void)fit;
@end
@implementation NetworkCanvas {
    CGFloat _zoom;
    NSPoint _offset, _last;
    NSSize _previous;
}
- (BOOL)isFlipped {
    return YES;
}
- (void)fit {
    _previous = self.bounds.size;
    _zoom = MIN(_previous.width / 638., _previous.height / 675.);
    _offset =
        NSMakePoint((_previous.width - 638 * _zoom) / 2, (_previous.height - 675 * _zoom) / 2);
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirty {
    [color(.065, .08, .105) setFill];
    NSRectFill(self.bounds);
    if (!NSEqualSizes(self.bounds.size, _previous))
        [self fit];
    if (!_zoom)
        return;
    [NSGraphicsContext saveGraphicsState];
    auto tx = [NSAffineTransform transform];
    [tx translateXBy:_offset.x yBy:_offset.y];
    [tx scaleBy:_zoom];
    [tx concat];
    for (int y = 0; y < 675; y += 16)
        for (int x = 0; x < 638; x += 16) {
            [color(.15, .18, .21) setFill];
            NSRectFill(NSMakeRect(x, y, 1.4, 1.4));
        }
    // Reference tile has no HIP ports. Keep it separate from the network.
    auto tile = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(14, 14, 181, 66)
                                                xRadius:7
                                                yRadius:7];
    [(_disney ? color(.32, .22, .15) : color(.17, .15, .14)) setFill];
    [tile fill];
    [amber() setStroke];
    tile.lineWidth = _disney ? 2 : 1;
    [tile stroke];
    [@"Disney VDB" drawAtPoint:NSMakePoint(26, 24)
                withAttributes:@{
                    NSFontAttributeName : [NSFont boldSystemFontOfSize:15],
                    NSForegroundColorAttributeName : amber()
                }];
    [@"External reference" drawAtPoint:NSMakePoint(26, 47)
                        withAttributes:@{
                            NSFontAttributeName : [NSFont systemFontOfSize:13],
                            NSForegroundColorAttributeName : NSColor.whiteColor
                        }];
    NSArray *names = [_nodes valueForKey:@"name"];
    for (NSDictionary *node in _nodes) {
        NSRect b = nodeBox(node);
        NSArray *inputs = node[@"inputs"];
        for (NSUInteger j = 0; j < inputs.count; j++) {
            NSUInteger i = [names indexOfObject:inputs[j]];
            if (i == NSNotFound)
                continue;
            NSRect a = nodeBox(_nodes[i]);
            BOOL active = !_disney && (i == _selected || node == _nodes[_selected]);
            NSColor *stroke = active ? teal() : color(.43, .51, .60);
            [stroke setStroke];
            [stroke setFill];
            auto path = [NSBezierPath bezierPath];
            CGFloat shift = (j - (inputs.count - 1) * .5) * 31;
            NSPoint p, q;
            if (b.origin.x - a.origin.x > 300) {
                p = NSMakePoint(NSMidX(a), NSMaxY(a));
                q = NSMakePoint(NSMidX(b), NSMaxY(b));
                [path moveToPoint:p];
                [path lineToPoint:NSMakePoint(p.x, 668)];
                [path lineToPoint:NSMakePoint(q.x, 668)];
                [path lineToPoint:q];
            } else if (a.origin.x == b.origin.x && fabs(a.origin.y - b.origin.y) < 65) {
                BOOL down = b.origin.y > a.origin.y;
                p = NSMakePoint(NSMidX(a), down ? NSMaxY(a) : NSMinY(a));
                q = NSMakePoint(NSMidX(b) + shift, down ? NSMinY(b) : NSMaxY(b));
                [path moveToPoint:p];
                [path lineToPoint:q];
            } else {
                // Long links use the inter-column gutter, including the clip bypass.
                BOOL right = NSMidX(b) > NSMidX(a);
                if (a.origin.x == b.origin.x)
                    right = NSMidX(b) > 400;
                p = NSMakePoint(right ? NSMaxX(a) : NSMinX(a), NSMidY(a));
                q = NSMakePoint((right != (a.origin.x == b.origin.x)) ? NSMinX(b) : NSMaxX(b),
                                NSMidY(b) + shift * .25);
                CGFloat gutter = p.x + (right ? 1 : -1) * (a.origin.x == b.origin.x ? 8 : 20);
                [path moveToPoint:p];
                [path lineToPoint:NSMakePoint(gutter, p.y)];
                [path lineToPoint:NSMakePoint(gutter, q.y)];
                [path lineToPoint:q];
            }
            path.lineWidth = active ? 2.4 : 1.35;
            [path stroke];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(q.x - 3.5, q.y - 3.5, 7, 7)] fill];
        }
    }
    for (NSUInteger i = 0; i < _nodes.count; i++) {
        NSRect box = nodeBox(_nodes[i]);
        BOOL selected = !_disney && i == _selected;
        auto path = [NSBezierPath bezierPathWithRoundedRect:box xRadius:6 yRadius:6];
        [(selected ? color(.10, .29, .32) : color(.14, .17, .215)) setFill];
        [path fill];
        [(selected ? teal() : color(.26, .31, .37)) setStroke];
        path.lineWidth = selected ? 2 : 1;
        [path stroke];
        [((i == 17 || i == 18 || i == 20 || i >= 26) ? color(.48, .53, .60) : teal()) setFill];
        NSRectFill(NSMakeRect(box.origin.x + 6, box.origin.y + 8, 3, 21));
        NSString *name = _nodes[i][@"name"];
        if ([name isEqual:@"HERO_CLOUD_AMBIEND_OCCLUSION"])
            name = @"HERO · Ambient occlusion";
        CGFloat font =
            MIN(14., 14 * 157 /
                         [name sizeWithAttributes:@{
                             NSFontAttributeName : [NSFont systemFontOfSize:14
                                                                     weight:NSFontWeightMedium]
                         }]
                             .width);
        [name drawAtPoint:NSMakePoint(box.origin.x + 15, NSMidY(box) - font * .62)
            withAttributes:@{
                NSFontAttributeName : [NSFont systemFontOfSize:font weight:NSFontWeightMedium],
                NSForegroundColorAttributeName : selected ? NSColor.whiteColor
                                                          : color(.83, .87, .93)
            }];
    }
    [NSGraphicsContext restoreGraphicsState];
}
- (void)mouseDown:(NSEvent *)e {
    _last = [self convertPoint:e.locationInWindow fromView:nil];
    auto p = NSMakePoint((_last.x - _offset.x) / _zoom, (_last.y - _offset.y) / _zoom);
    if (NSPointInRect(p, NSMakeRect(14, 14, 181, 66))) {
        self.showDisney();
        return;
    }
    for (NSUInteger i = 0; i < _nodes.count; i++)
        if (NSPointInRect(p, nodeBox(_nodes[i]))) {
            self.choose(i);
            break;
        }
}
- (void)mouseDragged:(NSEvent *)e {
    auto p = [self convertPoint:e.locationInWindow fromView:nil];
    _offset.x += p.x - _last.x;
    _offset.y += p.y - _last.y;
    _last = p;
    self.needsDisplay = YES;
}
- (void)zoomBy:(CGFloat)factor event:(NSEvent *)e {
    auto p = [self convertPoint:e.locationInWindow fromView:nil];
    CGFloat scale = std::clamp(_zoom * factor, .4, 3.) / _zoom;
    _offset.x = p.x + (_offset.x - p.x) * scale;
    _offset.y = p.y + (_offset.y - p.y) * scale;
    _zoom *= scale;
    self.needsDisplay = YES;
}
- (void)magnifyWithEvent:(NSEvent *)e {
    [self zoomBy:1 + e.magnification event:e];
}
- (void)scrollWheel:(NSEvent *)e {
    [self zoomBy:exp(e.scrollingDeltaY * .012) event:e];
}
@end

@interface NetworkRoot : NSView
@end
@implementation NetworkRoot
- (BOOL)isFlipped {
    return YES;
}
- (void)drawRect:(NSRect)r {
    [color(.105, .12, .15) setFill];
    NSRectFill(r);
}
@end

static NSBitmapImageRep *bitmap(const cloud::Image &img) {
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
    return rep;
}
static NSImage *picture(NSBitmapImageRep *rep) {
    auto image = [[NSImage alloc] initWithSize:rep.size];
    [image addRepresentation:rep];
    return image;
}
static NSString *text(const std::string &s) { return [NSString stringWithUTF8String:s.c_str()]; }
static NSString *latest(NSString *base) {
    auto fm = NSFileManager.defaultManager;
    NSString *root = [base stringByAppendingPathComponent:@"Shape/runs"];
    NSArray *runs = [[fm contentsOfDirectoryAtPath:root error:nil]
        sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *name in runs.reverseObjectEnumerator) {
        NSString *dir = [root stringByAppendingPathComponent:name];
        NSData *raw =
            [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"shape.json"]];
        if (!raw)
            continue;
        NSDictionary *manifest = [NSJSONSerialization JSONObjectWithData:raw options:0 error:nil];
        if ([manifest[@"pass"] boolValue] && [manifest[@"lift"] doubleValue] == 1 &&
            [fm fileExistsAtPath:[dir stringByAppendingPathComponent:@"density.vdb"]])
            return dir;
    }
    return nil;
}

static const struct {
    double low, high;
    bool whole;
} limits[] = {{0, 1000000, true}, {.2, 8, false},     {.1, 2, false},  {0, 3, false},
              {0, 1000000, true}, {0, 2, false},      {.1, 4, false},  {.1, 4, false},
              {1, 6, true},       {.01, 1000, false}, {0, 100, false}, {0, 1, false},
              {1.8, 3, false},    {0, 12, true},      {0, 1, true},    {-1, 4294967295., true}};
@implementation NetworkWindow {
    NSMutableArray<NSTextField *> *_fields, *_labels;
    NSButton *_apply, *_defaults, *_result;
    NSWindow *_window;
    NetworkRoot *_root;
    NetworkCanvas *_canvas;
    NSButton *_fit, *_expand, *_reload;
    NSTextField *_heading, *_legend, *_title, *_info, *_a, *_b, *_status;
    NSSegmentedControl *_view, *_tabs, *_style;
    NSTableView *_table;
    NSScrollView *_scroll;
    NSImageView *_left, *_right;
    HeroPreview *_preview, *_reference;
    NSPopUpButton *_referenceSource;
    NSTextField *_referenceStatus;
    NSImage *_referencePoints[2];
    NSImage *_previousPoints[2];
    BOOL _pairedLaunch, _previousLaunch, _traceLaunch;
    NSView *_traceControls;
    NSBitmapImageRep *_testLeft, *_testRight;
    SeedRun *_cook;
    NSString *_activeRoot, *_lastSeed;
    NSSegmentedControl *_basis;
    NSTextField *_seedField, *_job, *_seedTitle;
    NSButton *_generate;
    NSButton *_reset;
    NSSegmentedControl *_output;
    NSImage *_disneyImages[2];
    NSArray *_disneyRows, *_stageRows;
    NSString *_stage;
    BOOL _loadingDisney, _quitting;

    NSString *_test;
    int _step;
    NSInteger _nextNode;
    NSRect _savedFrame;
    NSImage *_particles[2];
    NSArray *_pointRows[2];

    NSArray *_rows;
    NSString *_run, *_previousRun;
    dispatch_queue_t _worker;
}
- (NSTextField *)label:(NSString *)name size:(int)size {
    auto l = [NSTextField labelWithString:name];
    l.font = [NSFont systemFontOfSize:size weight:NSFontWeightMedium];
    l.lineBreakMode = NSLineBreakByTruncatingTail;
    [_root addSubview:l];
    return l;
}
- (NSSegmentedControl *)segments:(NSArray *)names {
    auto c = [NSSegmentedControl segmentedControlWithLabels:names
                                               trackingMode:NSSegmentSwitchTrackingSelectOne
                                                     target:self
                                                     action:@selector(change:)];
    c.selectedSegment = 0;
    [_root addSubview:c];
    return c;
}
- (instancetype)initWithQueue:(dispatch_queue_t)queue {
    if (!(self = [super init]))
        return nil;
    _worker = queue;
    auto screen = NSScreen.mainScreen.visibleFrame;
    auto rect =
        NSMakeRect(0, 0, MIN(1520, screen.size.width - 30), MIN(936, screen.size.height - 52));
    _window = [[NSWindow alloc]
        initWithContentRect:rect
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                            NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    _window.title = @"Cahokia   /   Basic Billowy Cloud";
    _window.releasedWhenClosed = NO;
    _window.contentMinSize = NSMakeSize(1080, 640);
    _window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _root = [[NetworkRoot alloc] initWithFrame:rect];
    _window.contentView = _root;
    _canvas = [NetworkCanvas new];
    auto file = [NSBundle.mainBundle pathForResource:@"Billowy" ofType:@"json"];
    _canvas.nodes = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:file]
                                                    options:0
                                                      error:nil];
    _canvas.selected = 16;
    __weak NetworkWindow *weak = self;
    _canvas.choose = ^(NSInteger index) {
      [weak select:index];
    };
    _canvas.showDisney = ^{
      [weak disney];
    };
    [_root addSubview:_canvas];
    _heading = [self label:@"Basic Billowy    /    28 nodes" size:16];
    _legend = [self label:@"Teal   ·   Native stage       Gray   ·   Input or settings" size:12];
    _legend.textColor = NSColor.secondaryLabelColor;
    _fit = [NSButton buttonWithTitle:@"Fit" target:_canvas action:@selector(fit)];
    _expand = [NSButton checkboxWithTitle:@"Hide graph" target:self action:@selector(change:)];
    _reload = [NSButton buttonWithTitle:@"Reload" target:self action:@selector(load)];
    _view = [self segments:@[ @"Compare", @"Procedural", @"Disney", @"Points" ]];
    _view.selectedSegment = 1;
    _output = [self segments:@[ @"Base", @"Body" ]];
    _style = [self segments:@[ @"Shaded", @"Slice" ]];
    _tabs = [self segments:@[ @"Attributes", @"Parameters", @"Inputs" ]];
    _title = [self label:@"" size:16];
    _info = [self label:@"" size:12];
    _info.textColor = NSColor.secondaryLabelColor;
    _a = [self label:@"" size:13];
    _a.textColor = teal();
    _b = [self label:@"Disney   /   Half resolution" size:13];
    _b.textColor = amber();
    _status = [self label:@"" size:12];
    _status.textColor = NSColor.secondaryLabelColor;
    _test = NSProcessInfo.processInfo.environment[@"CAHOKIA_NETWORK_TEST"];
    _previousLaunch = [NSProcessInfo.processInfo.arguments containsObject:@"--compare-previous"];
    _traceLaunch = [NSProcessInfo.processInfo.arguments containsObject:@"--compare-trace"];
    _pairedLaunch = _traceLaunch || _previousLaunch ||
                    [NSProcessInfo.processInfo.arguments containsObject:@"--compare-houdini"];
    _lastSeed = (_test || (_pairedLaunch && !_traceLaunch)) ? @"42" : SeedRun.defaultSeed;
    // A saved variant encodes all generator settings. Loading that key prevents
    // the seed field alone from accidentally requesting a different cloud.
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    NSUInteger saved = [args indexOfObject:@"--saved-run"];
    if (saved != NSNotFound && saved+1 < args.count) {
        NSString *key = args[saved+1];
        NSCharacterSet *bad =
            [NSCharacterSet characterSetWithCharactersInString:@"0123456789.,eE+-"].invertedSet;
        if ([key rangeOfCharacterFromSet:bad].location == NSNotFound &&
            [key hasPrefix:@(key.longLongValue).stringValue] && [SeedRun ready:key])
            _lastSeed = key;
        else if (_test)
            exit(19);
    }
    _referenceSource = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [_referenceSource addItemsWithTitles:@[
        @"Houdini VDB", @"Native · Houdini tables", @"Disney VDB", @"Previous · Seed 42", @"Same node · Preview"
    ]];
    _referenceSource.target = self;
    _referenceSource.action = @selector(change:);
    [_root addSubview:_referenceSource];
    _referenceStatus = [self label:@"" size:12];
    _referenceStatus.textColor = amber();
    if (_pairedLaunch) {
        _view.selectedSegment = 0;
        _expand.state = NSControlStateValueOn;
    }
    if (!_test && [NSProcessInfo.processInfo.arguments containsObject:@"--edit-shape"]) {
        _expand.state = NSControlStateValueOff;
        _canvas.selected = 0;
        _tabs.selectedSegment = 1;
    }
    // Preserve the original Disney check and support a partial viewer restore.
    BOOL captured = [NSFileManager.defaultManager
        isReadableFileAtPath:[SeedRun.study
                                 stringByAppendingPathComponent:@"hero/reference/HERO_CLOUD.vdb"]];
    if (!_pairedLaunch && (_test || !captured))
        [_referenceSource selectItemAtIndex:2];
    if (_previousLaunch)
        [_referenceSource selectItemAtIndex:3];
    if (_traceLaunch) [_referenceSource selectItemAtIndex:4];
    _activeRoot = [SeedRun rootForSeed:_lastSeed];
    _basis = [self segments:@[ @"Native", @"Houdini tables" ]];
    [_basis setEnabled:[NSFileManager.defaultManager
                           isReadableFileAtPath:[SeedRun.study stringByAppendingPathComponent:
                                                                   @"hero/chain/HERO_CLOUD.vdb"]]
            forSegment:1];
    _basis.action = @selector(basisChanged:);
    _basis.toolTip =
        @"Switch between generated noise and the saved Houdini-calibrated native chain";
    _seedTitle = [self label:@"Seed" size:12];
    _seedField =
        [NSTextField textFieldWithString:[_lastSeed componentsSeparatedByString:@","].firstObject];
    _seedField.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
    [(NSTextFieldCell *)_seedField.cell setSendsActionOnEndEditing:NO];
    _seedField.target = self;
    _seedField.action = @selector(startSeed:);
    _seedField.toolTip =
        @"Unsigned integer from 0 to 4294967295. Return generates or loads the seed.";
    _generate = [NSButton buttonWithTitle:@"Generate" target:self action:@selector(startSeed:)];
    _generate.toolTip = @"Reuse a native cloud or generate from independent particles";
    [_root addSubview:_seedField];
    [_root addSubview:_generate];
    _job = [self
        label:[@"Seed "
                  stringByAppendingString:[_lastSeed componentsSeparatedByString:@","].firstObject]
         size:12];
    _job.textColor = teal();
    _cook = [SeedRun new];
    _cook.progress = ^(NSString *label) {
      [weak progress:label];
    };
    _cook.finished = ^(NSString *seed, NSString *error) {
      [weak cooked:seed error:error];
    };
    _preview = [[HeroPreview alloc] initWithQueue:queue status:_status testing:_test != nil];
    _traceControls = [_preview traceControls];
    [_root addSubview:_traceControls];
    if (_traceLaunch) [_preview setTraceSamples:_test ? 8 : 128];
    _preview.completed = ^(NSBitmapImageRep *rep, NSArray *rows, NSString *path) {
      [weak rendered:rep rows:rows path:path];
    };
    _preview.failed = ^(NSString *error) {
      if (weak && getenv("CAHOKIA_NETWORK_TEST"))
          exit(2);
    };
    _reset = [NSButton buttonWithTitle:@"Reset" target:_preview action:@selector(reset:)];
    _reset.keyEquivalent = @"0";
    _reset.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    [_root addSubview:_reset];
    _reference = [[HeroPreview alloc] initWithQueue:queue
                                             status:_referenceStatus
                                            testing:_test != nil];
    [_preview linkCameraTo:_reference];
    _reference.failed = _preview.failed;
    if (_test && _pairedLaunch) {
        _reference.completed = ^(NSBitmapImageRep *rep, NSArray *, NSString *) {
          [weak verifyPair:rep right:YES];
        };
    }
    _left = _preview.canvas;
    _right = _reference.canvas;
    _left.toolTip = @"Drag to orbit · Shift-drag to pan · Scroll or pinch to zoom · ⌘0 to reset";
    for (NSImageView *img in @[ _left, _right ]) {
        img.imageScaling = NSImageScaleProportionallyUpOrDown;
        img.wantsLayer = YES;
        img.layer.backgroundColor = color(.055, .067, .09).CGColor;
    }
    _scroll = [NSScrollView new];
    _scroll.hasVerticalScroller = YES;
    _scroll.hasHorizontalScroller = YES;
    _table = [NSTableView new];
    _table.delegate = self;
    _table.dataSource = self;
    _table.usesAlternatingRowBackgroundColors = YES;
    _table.rowHeight = 22;
    _table.allowsMultipleSelection = YES;
    _table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    _scroll.documentView = _table;
    for (NSView *v in @[ _fit, _expand, _reload, _scroll, _left, _right ])
        [_root addSubview:v];
    _window.delegate = self;
    [self buildEditors];
    [_window center];
    [self layout];
    return self;
}
- (void)show {
    if (!getenv("CAHOKIA_NETWORK_TEST")) {
        [_window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
    }
    if (!_basis.selectedSegment && ![SeedRun ready:_lastSeed]) {
        // A new installation has neither captured volumes nor point samples.
        _activeRoot = nil;
        if (!_cook.running)
            [self startSeed:nil];
        [self refresh];
        return;
    }
    if (!_run)
        [self load];
    else
        [self refresh];
}
- (BOOL)cancelBeforeQuit {
    if (!_cook.running)
        return NO;
    _quitting = YES;
    [_cook cancel];
    return YES;
}
- (void)purgeStages {
    [_preview purgeStages];
}
- (void)windowWillClose:(NSNotification *)note {
    [self purgeStages];
    [_cook cancel];
    [_preview stop];
    [_reference stop];
    _stage = nil;
}
- (void)windowDidResize:(NSNotification *)n {
    [self layout];
}
// Keep both drafts alive across selection changes, including the asynchronous
// point preview refresh. Field order matches the native CLI argument lists.
- (void)buildEditors {
    NSArray *names = @[
        @"Shape seed", @"Length", @"Width", @"Distortion", @"Offset", @"Lift", @"Min radius",
        @"Max radius", @"Generations", @"Element size", @"Amplitude", @"Roughness", @"Lacunarity",
        @"Octaves", @"Raw (0/1)", @"Noise seed"
    ];
    NSArray *values = [SeedRun parameters:_lastSeed];
    _fields = [NSMutableArray array];
    _labels = [NSMutableArray array];
    for (NSUInteger i = 0; i < names.count; i++) {
        auto label = [self label:names[i] size:12];
        [_labels addObject:label];
        auto f = [NSTextField textFieldWithString:values[i]];
        f.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
        [(NSTextFieldCell *)f.cell setSendsActionOnEndEditing:NO];
        f.target = self;
        f.action = @selector(startSeed:);
        f.toolTip = [self hint:(int) i];
        [_root addSubview:f];
        [_fields addObject:f];
    }
    _apply = [NSButton buttonWithTitle:@"Regenerate" target:self action:@selector(startSeed:)];
    _defaults = [NSButton buttonWithTitle:@"Node defaults"
                                   target:self
                                   action:@selector(defaultNode:)];
    _result = [NSButton buttonWithTitle:@"Show HERO_CLOUD"
                                 target:self
                                 action:@selector(showResult:)];
    for (NSButton *button in @[ _apply, _defaults, _result ])
        [_root addSubview:button];
}
- (void)showResult:(id)sender {
    [self select:16];
}
- (void)defaultNode:(id)sender {
    [self inspector];
    NSArray *values = [SeedRun parameters:@"42"];
    for (int j = 0; j < 16; j++)
        if (!_fields[j].hidden)
            _fields[j].stringValue = values[j];
}
- (BOOL)editingNode {
    return !_basis.selectedSegment && !_canvas.disney && _canvas.selected < 2 &&
           _tabs.selectedSegment == 1;
}
- (void)layoutEditor {
    BOOL edit = [self editingNode];
    _scroll.hidden = edit;
    NSRect box = _scroll.frame;
    CGFloat col = floor(box.size.width / 3);
    for (int j = 0; j < 16; j++) {
        auto f = _fields[j], label = _labels[j];
        label.hidden = f.hidden = !edit || (j < 9) != (_canvas.selected == 0);
        f.enabled = !_cook.running;
        int k = j < 9 ? j : j - 9;
        CGFloat x = box.origin.x + col * (k % 3), y = box.origin.y + 26 * (k / 3);
        label.frame = NSMakeRect(x, y + 3, 87, 20);
        f.frame = NSMakeRect(x + 88, y, col - 98, 23);
    }
    CGFloat x = box.origin.x, y = box.origin.y + 78;
    _apply.hidden = _defaults.hidden = _result.hidden = !edit;
    _apply.enabled = _defaults.enabled = !_cook.running;
    _apply.frame = NSMakeRect(x, y, 160, 28);
    _defaults.frame = NSMakeRect(x + 164, y, 130, 28);
    _result.frame = NSMakeRect(x + 298, y, 173, 28);
}
- (NSString *)hint:(int)i {
    auto p = limits[i];
    NSString *range = [NSString
        stringWithFormat:@"%@%@ to %@", p.whole ? @"Integer  " : @"", @(p.low), @(p.high)];
    if (i == 15)
        return @"−1 follows the main seed. Use 0 to 4294967295 for Mountain only.";
    if (i == 14)
        return @"0 remaps noise using its distribution. 1 uses the raw noise.";
    return range;
}
- (NSString *)runKey {
    NSMutableArray *values = [NSMutableArray array];
    for (int j = 0; j < 16; j++) {
        auto f = _fields[j];
        NSScanner *scan = [NSScanner scannerWithString:f.stringValue];
        auto p = limits[j];
        double n;
        BOOL order = j == 7;
        if (![scan scanDouble:&n] || !scan.isAtEnd || !(n >= p.low && n <= p.high) ||
            (p.whole && floor(n) != n) || (order && n < [values[6] doubleValue])) {
            _tabs.selectedSegment = 1;
            [self select:j < 9 ? 0 : 1];
            _info.stringValue =
                [NSString stringWithFormat:@"%@  ·  %@", _labels[j].stringValue,
                                           order ? @"Must be at least Min radius and at most 4"
                                                 : [self hint:j]];
            _info.textColor = amber();
            [f selectText:nil];
            return nil;
        }
        NSString *value = p.whole ? @((long long)n).stringValue : @((float)n).stringValue;
        [values addObject:value];
    }
    if ([values isEqual:[SeedRun parameters:@"42"]])
        return _seedField.stringValue;
    return [NSString
        stringWithFormat:@"%@,%@", _seedField.stringValue, [values componentsJoinedByString:@","]];
}
- (void)layout {
    CGFloat w = _root.bounds.size.width, h = _root.bounds.size.height;
    BOOL hide = _expand.state, compare = _view.selectedSegment == 0;
    CGFloat l = hide ? 0 : std::min(690., w * .455), x = l + 16, r = w - x - 16;
    for (NSView *v in @[ _canvas, _fit, _legend, _heading ])
        v.hidden = hide;
    _heading.frame = NSMakeRect(16, 16, 275, 24);
    _canvas.frame = NSMakeRect(12, 53, MAX(l - 14, 1), h - 94);
    _fit.frame = NSMakeRect(l - 70, 12, 62, 30);
    _legend.frame = NSMakeRect(16, h - 30, MAX(1, l - 20), 20);
    _expand.frame = NSMakeRect(x, 18, 105, 22);
    _view.frame = NSMakeRect(x + 110, 14, 307, 28);
    _style.frame = NSMakeRect(x + r - 138, 14, 138, 28);
    _basis.frame = NSMakeRect(x, 47, 193, 28);
    _seedTitle.frame = NSMakeRect(x + 205, 52, 36, 20);
    _seedField.frame = NSMakeRect(x + 242, 49, 101, 24);
    _generate.frame = NSMakeRect(x + 348, 46, 99, 30);
    _job.frame = NSMakeRect(x + 452, 52, r - 452, 20);
    CGFloat width = compare ? (r - 10) * .5 : r;
    CGFloat height = MIN(h - 337, ceil(width * .625));
    _reset.frame = NSMakeRect(x + width - 76, 80, 76, 28);
    _output.frame = NSMakeRect(x + width - 196, 80, 120, 28);
    _a.frame = NSMakeRect(x, 86, MAX(1, width - (_output.hidden ? 80 : 198)), 20);
    _b.frame = NSMakeRect(x + width + 10, 86, width, 20);
    _left.frame = NSMakeRect(x, 112, width, height);
    _right.frame = NSMakeRect(x + width + 10, 112, width, height);
    BOOL fixedDisney = _referenceSource.indexOfSelectedItem == 2;
    _right.hidden = _referenceSource.hidden = !compare;
    _referenceSource.frame = NSMakeRect(x + width + 10, 80, 194, 28);
    _referenceStatus.frame = _b.frame = NSMakeRect(x + width + 212, 86, MAX(1, width - 202), 20);
    _referenceStatus.hidden = !compare || fixedDisney;
    _b.hidden = !compare || !fixedDisney;
    CGFloat y = height + 127;
    _title.frame = NSMakeRect(x, y, r - 286, 25);
    _tabs.frame = NSMakeRect(x + r - 280, y, 280, 27);
    _info.frame = NSMakeRect(x, y + 31, r, 21);
    _scroll.frame = NSMakeRect(x, y + 59, r, h - y - 103);
    [self layoutEditor];
    _traceControls.frame = NSMakeRect(x + r - 343, h - 37, 252, 28);
    _status.frame = NSMakeRect(x, h - 31, r - 348, 20);
    _reload.frame = NSMakeRect(w - 94, h - 37, 82, 30);
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    return _rows.count;
}
- (NSView *)tableView:(NSTableView *)table
    viewForTableColumn:(NSTableColumn *)col
                   row:(NSInteger)row {
    NSTextField *f = [table makeViewWithIdentifier:col.identifier owner:self];
    if (!f) {
        f = [NSTextField labelWithString:@""];
        f.identifier = col.identifier;
        f.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
        f.lineBreakMode = NSLineBreakByTruncatingTail;
    }
    f.stringValue = _rows[row][col.identifier.integerValue];
    f.toolTip = f.stringValue;
    return f;
}
- (void)columns:(NSArray *)names rows:(NSArray *)rows {
    // AppKit can request the old visible row range while adding columns.
    // Invalidate it before switching between grid, port and particle schemas.
    _rows = nil;
    [_table reloadData];
    for (NSTableColumn *col in _table.tableColumns.copy)
        [_table removeTableColumn:col];
    for (NSUInteger i = 0; i < names.count; i++) {
        auto col = [[NSTableColumn alloc] initWithIdentifier:@(i).stringValue];
        col.title = names[i];
        col.width = names.count == 5 ? (i ? 112 : 64) : (i ? 380 : 183);
        [_table addTableColumn:col];
    }
    _rows = rows;
    [_table reloadData];
    [_table sizeLastColumnToFit];
    if (_rows.count)
        [_table scrollRowToVisible:0];
}
- (void)progress:(NSString *)label {
    _job.stringValue = label;
    _job.toolTip = label;
    NSLog(@"Seed %@ %@", _seedField.stringValue, label);
}
- (NSString *)heroPath {
    return [_activeRoot stringByAppendingPathComponent:@"hero/chain/HERO_CLOUD.vdb"];
}
- (void)startSeed:(id)sender {
    if (_cook.running) {
        [_cook cancel];
        _job.stringValue = @"Cancelling…";
        return;
    }
    NSString *value = [_seedField.stringValue
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSCharacterSet *invalid =
        [NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet;
    if (!value.length || value.length > 10 ||
        [value rangeOfCharacterFromSet:invalid].location != NSNotFound ||
        value.longLongValue > UINT32_MAX) {
        _job.stringValue = @"Enter 0–4294967295";
        [_seedField selectText:nil];
        return;
    }
    _seedField.stringValue = @(value.longLongValue).stringValue;
    NSString *key = [self runKey];
    if (!key)
        return;
    if ([self editingNode])
        [self inspector];
    _basis.selectedSegment = 0;
    _basis.enabled = _seedField.enabled = NO;
    _generate.title = @"Cancel";
    [_cook start:key previous:_lastSeed];
    [self layoutEditor];
}
- (void)basisChanged:(id)sender {
    if (_basis.selectedSegment == 0) {
        _seedField.enabled = _generate.enabled = YES;
        _seedField.stringValue = [_lastSeed componentsSeparatedByString:@","].firstObject;
        if ([SeedRun ready:_lastSeed]) {
            _activeRoot = [SeedRun rootForSeed:_lastSeed];
            _job.stringValue = [@"Seed "
                stringByAppendingString:[_lastSeed componentsSeparatedByString:@","].firstObject];
            [self refresh];
        } else
            [self startSeed:nil];
    } else {
        _seedField.enabled = _generate.enabled = NO;
        _activeRoot = SeedRun.study;
        _job.stringValue = @"Calibrated";
        [self refresh];
    }
}
- (void)cooked:(NSString *)seed error:(NSString *)error {
    if (_quitting) {
        [NSApp replyToApplicationShouldTerminate:YES];
        return;
    }
    _basis.enabled = YES;
    _generate.title = @"Generate";
    if (error) {
        _basis.selectedSegment = [_activeRoot isEqual:SeedRun.study] ? 1 : 0;
        _job.stringValue = error;
        _job.toolTip = error;
        if ([error isEqual:@"Cancelled"])
            _seedField.stringValue = [_lastSeed componentsSeparatedByString:@","].firstObject;
        if (_test) {
            NSLog(@"%@", error);
            exit(12);
        }
    } else {
        _lastSeed = seed;
        _seedField.stringValue = [seed componentsSeparatedByString:@","].firstObject;
        _activeRoot = [SeedRun rootForSeed:seed];
        _job.stringValue = [@"Seed " stringByAppendingString:_seedField.stringValue];
        _job.toolTip = nil;
        if (!_test)
            [NSUserDefaults.standardUserDefaults setObject:seed forKey:@"BillowySeed"];
        if (_test && getenv("CAHOKIA_SPARSE_TEST") && _step==6) {
            [self showResult:nil];
        } else if (_test && _pairedLaunch && getenv("CAHOKIA_NODE_TEST")) {
            if (_view.selectedSegment != 0 || !NSEqualRects(_savedFrame, _left.frame) ||
                _tabs.selectedSegment != 1 || _canvas.selected != _step - 2)
                exit(17);
            [self showResult:nil];
        } else if (_canvas.selected == 17 || _canvas.selected == 18 || _canvas.disney)
            [self select:16];
        else
            [self refresh];
    }
    _seedField.enabled = _generate.enabled = _basis.selectedSegment == 0;
    [self layoutEditor];
}

- (void)disney {
    _view.selectedSegment = 2;
    [self change:_view];
}
- (void)select:(NSInteger)i {
    _canvas.selected = i;
    // Selection never changes the single/compare layout. Points and Disney
    // are single-source overrides, so return to a single procedural view.
    if (_view.selectedSegment == 2 || (_view.selectedSegment == 3 && i > 1))
        _view.selectedSegment = 1;
    [self refresh];
}
- (void)change:(id)sender {
    if (sender == _view && _view.selectedSegment == 3 && _canvas.selected > 1)
        _canvas.selected = 1;
    [self refresh];
}
// Aliases below preserve density when a SOP only changes topology, storage
// or auxiliary fields. No per-node framing or normalization is applied.
- (NSString *)stageFile:(NSString *)name
                   root:(NSString *)source
                houdini:(BOOL)capture
                 detail:(NSString **)detail {
    NSString *root = SeedRun.study;
    if (!source)
        return nil;
    BOOL native = [source hasPrefix:[root stringByAppendingString:@"/native/"]] ||
                  [source hasPrefix:[root stringByAppendingString:@"/sparse/"]];
    NSString *chain = [source stringByAppendingPathComponent:@"corrected-chain/chain"];
    NSString *hero =
        [source stringByAppendingPathComponent:capture ? @"hero/reference" : @"hero/chain"];
    NSDictionary *corrected = @{
        @"cloudadjustdensityprofile1" : @"profile1",
        @"cloudbillowynoise2" : @"billowy2",
        @"cloudbillowynoise3" : @"billowy3",
        @"cloudadjustdensityprofile3" : @"profile3"
    };
    if (corrected[name]) {
        if (capture)
            return
                [root stringByAppendingPathComponent:[NSString stringWithFormat:@"reference/%@.vdb",
                                                                                name]];
        NSString *dir = !native && [corrected[name] isEqual:@"profile1"] ? root : source;
        return [dir
            stringByAppendingPathComponent:[NSString
                                               stringWithFormat:@"corrected-chain/chain/%@.vdb",
                                                                corrected[name]]];
    }
    if ([name isEqual:@"vdbfromparticles1"]) {
        if (capture)
            return [root.stringByDeletingLastPathComponent
                stringByAppendingPathComponent:@"Basic/reference.vdb"];
        *detail = native ? @"Independent spheres · Native Mountain and OpenVDB"
                         : @"Particle replay · Cached shape samples";
        return [(native ? chain : _previousRun) stringByAppendingPathComponent:@"density.vdb"];
    }
    if ([name isEqual:@"cloudclip5"]) {
        if (native) {
            *detail = @"Native clip · Keep density above world Y = 0.4";
            return [chain stringByAppendingPathComponent:@"clip5.vdb"];
        }
        *detail = @"Houdini density · Shared input to the corrected chain";
        return [root stringByAppendingPathComponent:@"reference/cloudclip5.vdb"];
    }
    if ([name isEqual:@"vdbfrompolygons2"]) {
        if (native) {
            *detail = @"Native wind surface · Signed distance rendered as solid interior";
            return [hero stringByAppendingPathComponent:@"vdbfrompolygons2.vdb"];
        }
        *detail = @"Houdini surface · Signed distance rendered as solid interior";
        return [root stringByAppendingPathComponent:@"hero/reference/vdbfrompolygons2.vdb"];
    }
    if ([name isEqual:@"cloudclip2"] && _output.selectedSegment == 1)
        name = @"body";
    if (!capture && [name isEqual:@"vdbactivate4"]) {
        *detail = @"Lower band · Activation adds empty voxels around this density";
        name = @"cloudclip2";
    }
    if ([name isEqual:@"convertvdb6"]) {
        *detail = @"Mesh node · Showing input density before polygon conversion";
        name = @"cloudclip1";
    }
    if ([name isEqual:@"blast1"])
        name = @"cloudclip1";
    if ([@[ @"blast2", @"convertvdb1", @"volumeslice4" ] containsObject:name])
        name = @"vdbcombine4";
    if ([@[ @"volumeambientocclusion1", @"HERO_CLOUD_AMBIEND_OCCLUSION" ] containsObject:name]) {
        *detail = @"Input density only · No ambient occlusion grid saved";
        name = @"HERO_CLOUD";
    }
    if ([@[ @"volumeblur", @"convertvdb2" ] containsObject:name]) {
        *detail = @"Sharpened density · Shared with HERO_CLOUD";
        name = @"HERO_CLOUD";
    }
    if ([name isEqual:@"cloud_multiscatter"] || [name isEqual:@"cloud_occlusion"]) {
        *detail = @"Lighting setup · No SOP volume output";
        return nil;
    }
    return [hero stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"vdb"]];
}
- (void)refresh {
    NSString *points = [_activeRoot isEqual:SeedRun.study]
                           ? _previousRun
                           : [_activeRoot stringByAppendingPathComponent:@"corrected-chain/chain"];
    if (points && ![points isEqual:_run])
        [self loadPoints:points];
    NSInteger i = _canvas.selected, mode = _view.selectedSegment;
    BOOL disney = mode == 2, pts = !disney && i < 2;
    NSDictionary *node = _canvas.nodes[i];
    NSString *name = node[@"name"];
    _canvas.disney = disney;
    _canvas.needsDisplay = YES;
    BOOL section = [name isEqual:@"volumeslice4"] && !disney;
    int style = int(_style.selectedSegment);
    NSInteger source = _referenceSource.indexOfSelectedItem;
    BOOL fixedDisney = mode == 0 && source == 2;
    if (fixedDisney || disney)
        [self ensureDisney];
    _output.hidden = disney || ![name isEqual:@"cloudclip2"];
    NSString *detail = @"Native density · Drag to orbit, Shift-drag to pan, scroll to zoom";
    NSString *file =
        (pts || disney) ? nil : [self stageFile:name root:_activeRoot houdini:NO detail:&detail];
    _style.enabled = !section && (!pts || mode == 0);
    _reset.hidden = !file || section || style;
    _traceControls.hidden = _reset.hidden;
    if (![_stage isEqual:file]) {
        _stage = file;
        _stageRows = nil;
    }
    if (file) {
        [_preview display:file slice:section || style];
    } else {
        [_preview stop];
        _left.image = pts ? _particles[i] : (disney ? _disneyImages[style] : nil);
        _status.stringValue =
            pts ? @"Point preview"
                : (disney ? (_left.image ? @"Disney · Metal" : @"Loading Disney…") : @"No volume");
    }
    // Both sides resolve the same selected stage, including clip output port.
    // Only Disney uses its own framing and a cached still.
    if (mode == 0 && !fixedDisney && file) {
        NSString *unused = nil;
        NSString *referenceRoot =
            source == 3 ? [SeedRun.study stringByAppendingPathComponent:@"seeded/42/Billowy"]
                        : SeedRun.study;
        NSString *reference = source == 4 ? file : [self stageFile:name
                                         root:referenceRoot
                                      houdini:source == 0
                                       detail:&unused];
        [_reference display:reference slice:section || style];
    } else {
        [_reference stop];
        if (fixedDisney)
            _right.image = _disneyImages[style];
        else if (mode == 0 && pts) {
            _right.image = source == 4 ? _particles[i] : (source == 0 ? _referencePoints[i] : _previousPoints[i]);
            _referenceStatus.stringValue = @"Points";
        } else
            _referenceStatus.stringValue = @"No volume";
    }
    _a.stringValue = disney ? _b.stringValue : name;
    if (file && SeedRun.sparse && ![_activeRoot isEqual:SeedRun.study]) {
        _a.stringValue = [NSString stringWithFormat:@"%@   ·   Sparse Metal %@",name,_seedField.stringValue];
        if ([name isEqual:@"vdbfromparticles1"])
            detail = @"Particle fog · Sparse Metal rasterization";
    } else if (file && [file hasPrefix:[SeedRun.study stringByAppendingString:@"/native/"]])
        _a.stringValue =
            [NSString stringWithFormat:@"%@   ·   Native %@", name,
                                       [_lastSeed componentsSeparatedByString:@","].firstObject];
    else if (file && [file hasPrefix:[SeedRun.study stringByAppendingString:@"/hero/chain/"]])
        _a.stringValue = [name stringByAppendingString:@"   ·   Calibrated"];
    _a.textColor = disney ? amber() : teal();
    _title.stringValue = disney ? @"Disney   /   VDB Read" : name;
    _title.toolTip = _title.stringValue;
    _info.stringValue =
        pts ? @"Point number, center and radius in scene units"
            : (disney ? @"Walt Disney Animation Studios   ·   wdas_cloud_half.vdb" : detail);
    _info.toolTip = _info.stringValue;
    [_tabs setEnabled:!disney forSegment:1];
    [_tabs setEnabled:!disney forSegment:2];
    if (disney)
        _tabs.selectedSegment = 0;
    [self layout];
    [self inspector];
}
- (void)inspector {
    NSInteger i = _canvas.selected;
    NSDictionary *node = _canvas.nodes[i];
    _info.textColor = NSColor.secondaryLabelColor;
    if ([self editingNode]) {
        _info.stringValue =
            i ? @"Noise seed −1 follows the main seed. Regenerate keeps the input spheres if "
                @"unchanged."
              : @"Edit the guides and sphere growth. Return rebuilds through HERO_CLOUD.";
        _info.toolTip = _info.stringValue;
        return;
    }
    if (_tabs.selectedSegment == 1) {
        [self columns:@[ @"Saved parameter", @"HIP value" ] rows:node[@"parameters"]];
    } else if (_tabs.selectedSegment == 2) {
        NSMutableArray *rows = [NSMutableArray array];
        for (NSString *name in node[@"inputs"])
            [rows addObject:@[ @(rows.count).stringValue, name ]];
        [self columns:@[ @"Input port", @"Source" ] rows:rows];
    } else if (!_canvas.disney && i < 2) {
        [self columns:@[ @"Point", @"P.x", @"P.y", @"P.z", @"pscale" ] rows:_pointRows[i]];
    } else {
        [self columns:@[ @"Grid attribute", @"Value" ]
                 rows:_canvas.disney ? _disneyRows : _stageRows];
    }
}
- (void)rendered:(NSBitmapImageRep *)rep rows:(NSArray *)rows path:(NSString *)path {
    if (![path isEqual:_stage])
        return;
    if (rows != _stageRows) {
        _stageRows = rows;
        if (!_tabs.selectedSegment)
            [self inspector];
    }
    if (_test && _pairedLaunch) {
        [self verifyPair:rep right:NO];
    } else if (_test && getenv("CAHOKIA_GENERATE_TEST")) {
        [self verifyGeneration:rep];
    } else if (_test)
        [self verify:rep];
}
- (void)ensureDisney {
    if (_loadingDisney || _disneyImages[0])
        return;
    _loadingDisney = YES;
    _b.stringValue = @"Disney · Loading…";
    dispatch_async(_worker, ^{
      @autoreleasepool {
          try {
              auto path =
                  [@"~/Downloads/wdas_cloud/wdas_cloud_half.vdb" stringByExpandingTildeInPath];
              cloud::Renderer gpu(NSBundle.mainBundle.resourcePath.fileSystemRepresentation);
              auto result = network::render(path.fileSystemRepresentation, true, gpu);
              auto shaded = bitmap(result.shaded), slice = bitmap(result.slice);
              auto rows = [NSMutableArray array];
              for (auto &[k, v] : result.attributes)
                  [rows addObject:@[ text(k), text(v) ]];
              if (self->_test)
                  [self save:shaded name:@"disney.png"];
              dispatch_async(dispatch_get_main_queue(), ^{
                self->_disneyImages[0] = picture(shaded);
                self->_disneyImages[1] = picture(slice);
                self->_disneyRows = rows;
                self->_loadingDisney = NO;
                self->_b.stringValue = @"Disney   /   Half resolution";
                if (self->_window.visible || self->_test)
                    [self refresh];
              });
          } catch (const std::exception &e) {
              auto msg = text(e.what());
              dispatch_async(dispatch_get_main_queue(), ^{
                self->_loadingDisney = NO;
                self->_b.stringValue = @"Disney unavailable";
                self->_b.toolTip = msg;
                if (self->_canvas.disney)
                    self->_status.stringValue = msg;
                if (self->_test)
                    exit(2);
              });
          }
      }
    });
}
- (void)load {
    _run = nil;
    [_preview stop];
    [_reference stop];
    _stage = nil;
    _stageRows = nil;
    _disneyImages[0] = _disneyImages[1] = nil;
    _disneyRows = nil;
    [self refresh];
}
- (void)loadPoints:(NSString *)directory {
    _run = directory;
    _previousRun = latest(SeedRun.study.stringByDeletingLastPathComponent);
    NSString *previous = _previousRun;
    NSString *shape =
        [directory isEqual:previous] ? @"shape3.points" : [SeedRun shapeFile:_lastSeed];
    for (int i = 0; i < 2; i++) {
        _particles[i] = _referencePoints[i] = _previousPoints[i] = nil;
        _pointRows[i] = nil;
    }
    dispatch_async(_worker, ^{
      @autoreleasepool {
          try {

              for (int j = 0; j < 2; j++) {
                  NSString *path =
                      [directory stringByAppendingPathComponent:j ? @"mountain.points" : shape];
                  auto pts = basic::readPoints(path.fileSystemRepresentation);
                  auto rows = [NSMutableArray array];
                  for (auto p : pts) {
                      auto row = [NSMutableArray arrayWithObject:@(rows.count).stringValue];
                      for (float v : {p.x, p.y, p.z, p.r})
                          [row addObject:[NSString stringWithFormat:@"%.6f", v]];
                      [rows addObject:row];
                  }
                  auto rep = bitmap(basic::spheres(pts, false));
                  // References are optional. A missing or damaged comparison
                  // must never prevent display of the native particle stream.
                  auto optionalImage = [](NSString *file) -> NSBitmapImageRep * {
                      if (!file || ![NSFileManager.defaultManager isReadableFileAtPath:file])
                          return nil;
                      try {
                          return bitmap(basic::spheres(
                              basic::readPoints(file.fileSystemRepresentation), false));
                      } catch (const std::exception &e) {
                          NSLog(@"Point comparison unavailable: %s", e.what());
                          return nil;
                      }
                  };
                  auto ref = optionalImage([SeedRun.study.stringByDeletingLastPathComponent
                      stringByAppendingPathComponent:j ? @"Basic/mountain1.points"
                                                       : @"Basic/cloudshapegenerate1.points"]);
                  auto prior = optionalImage([previous
                      stringByAppendingPathComponent:j ? @"mountain.points" : @"shape3.points"]);
                  dispatch_async(dispatch_get_main_queue(), ^{
                    if (self->_run != directory)
                        return;
                    self->_particles[j] = picture(rep);
                    self->_pointRows[j] = rows;
                    self->_referencePoints[j] = ref ? picture(ref) : nil;
                    self->_previousPoints[j] = prior ? picture(prior) : nil;
                    if (self->_canvas.selected == j && (self->_window.visible || self->_test))
                        [self refresh];
                  });
              }
          } catch (const std::exception &e) {
              auto msg = text(e.what());
              dispatch_async(dispatch_get_main_queue(), ^{
                if (self->_canvas.selected < 3)
                    self->_status.stringValue = msg;
                if (self->_test)
                    exit(2);
              });
          }
      }
    });
}
- (void)save:(NSBitmapImageRep *)rep name:(NSString *)name {
    if (![[rep representationUsingType:NSBitmapImageFileTypePNG
                            properties:@{}] writeToFile:[_test stringByAppendingPathComponent:name]
                                             atomically:YES])
        exit(3);
}
- (void)capture:(NSString *)name {
    [_root layoutSubtreeIfNeeded];
    auto rep = [_root bitmapImageRepForCachingDisplayInRect:_root.bounds];
    [_root cacheDisplayInRect:_root.bounds toBitmapImageRep:rep];
    [self save:rep name:name];
}
// Exercise the same selection callback as a canvas click. A moved camera
// must return to the same image after changing both SOP and pane mode.
- (void)verifyPair:(NSBitmapImageRep *)rep right:(BOOL)right {
    if (right)
        _testRight = rep;
    else
        _testLeft = rep;
    if (!_testLeft || !_testRight)
        return;
    BOOL nodes = getenv("CAHOKIA_NODE_TEST") != nullptr;
    NSString *name = (nodes ? @[ @"front", @"orbit", @"shape", @"mountain" ]
                            : @[ @"front", @"orbit", @"reset", @"base" ])[_step];
    [self save:_testLeft name:[name stringByAppendingString:@"-native.png"]];
    [self save:_testRight
          name:[name stringByAppendingString:_traceLaunch ? @"-preview.png" : _previousLaunch ? @"-previous.png" : @"-houdini.png"]];
    [self capture:[name stringByAppendingString:@"-viewer.png"]];
    _testLeft = _testRight = nil;
    if (_traceLaunch && getenv("CAHOKIA_TRACE_SEEDS")) {
        if (![SeedRun ready:_lastSeed] || ![[self runKey] isEqual:_lastSeed]) exit(20);
        NSLog(@"Loaded %@", _lastSeed);
        if (_step++ == 0) {
            _seedField.stringValue = NSProcessInfo.processInfo.environment[@"CAHOKIA_TRACE_SEEDS"];
            if (![SeedRun ready:[self runKey]]) exit(21);
            [_preview setTraceSamples:32];
            [self startSeed:nil];
            return;
        }
        exit(0);
    }
    if (nodes && _step) {
        if (_step == 3) {
            NSLog(@"Node regeneration passed");
            exit(0);
        }
        _savedFrame = _left.frame;
        _tabs.selectedSegment = 1;
        _canvas.choose(_step - 1);
        if (_step == 1) {
            _fields[8].stringValue = @"7";
            if ([self runKey])
                exit(18);
            [self inspector];
            _fields[8].stringValue = @"2";
            _fields[0].stringValue = @"12";
            _fields[1].stringValue = @"1.6";
        } else {
            _fields[10].stringValue = @"1.5";
            _fields[15].stringValue = @"76";
        }
        [self capture:_step == 1 ? @"shape-form.png" : @"mountain-form.png"];
        _step++;
        [_apply performClick:nil];
        return;
    }
    switch (_step++) {
    case 0:
        [_preview moveX:-.1 y:-.05 pan:NO];
        [_preview moveX:.04 y:.02 pan:YES];
        [_preview zoom:1.35];
        break;
    case 1:
        [_preview reset:nil];
        break;
    case 2:
        _canvas.choose(12);
        break;
    default:
        NSLog(@"Linked comparison passed");
        exit(0);
    }
}
- (void)verifyGeneration:(NSBitmapImageRep *)rep {
    NSString *seed = NSProcessInfo.processInfo.environment[@"CAHOKIA_GENERATE_TEST"];
    switch (_step++) {
    case 0:
        [self save:rep name:@"seed42.png"];
        [self capture:@"seed-ui.png"];
        _savedFrame = _left.frame;
        _seedField.stringValue = seed;
        [_generate performClick:nil];
        break;
    case 1:
        if (![_lastSeed isEqual:seed] || !NSEqualRects(_savedFrame, _left.frame))
            exit(13);
        [self save:rep name:@"generated.png"];
        [self capture:@"generated-ui.png"];
        _basis.selectedSegment = 1;
        [self basisChanged:nil];
        break;
    case 2:
        [self save:rep name:@"calibrated.png"];
        _basis.selectedSegment = 0;
        [self basisChanged:nil];
        break;
    default:
        [self save:rep name:@"cached.png"];
        NSLog(@"Generation checks passed");
        exit(0);
    }
}
- (void)verify:(NSBitmapImageRep *)rep {
    if (getenv("CAHOKIA_SPARSE_TEST")) {
        NSLog(@"Sparse graph test %d %@", _step, _stage);
        [self save:rep name:[NSString stringWithFormat:@"stage-%d.png",_step]];
        switch (_step++) {
        case 0: _savedFrame=_left.frame; [_preview moveX:-.12 y:.04 pan:NO]; break;
        case 1: _canvas.choose(2); break;
        case 2: _canvas.choose(12); break;
        case 3: _canvas.choose(16); break;
        case 4: [_preview setTraceSamples:8]; break;
        case 5:
            [_preview setTraceSamples:0];
            _tabs.selectedSegment=1;
            _canvas.choose(1);
            _fields[11].stringValue=@"0.6";
            [self startSeed:nil];
            break;
        case 6:
            if (_cook.running || ![_lastSeed containsString:@",0.6,"]) return;
            if (!NSEqualRects(_savedFrame,_left.frame)) exit(31);
            exit(0);
        default: exit(32);
        }
        return;
    }
    if (_stageRows.count < 9 || _canvas.nodes.count != 28)
        exit(4);
    NSLog(@"Graph step %d %@", _step, _stage);
    switch (_step++) {
    case 0:
        [self save:rep name:@"front.png"];
        if (getenv("CAHOKIA_NATIVE_TEST"))
            exit([SeedRun ready:_lastSeed] ? 0 : 13);
        [self capture:@"network.png"];
        _savedFrame = _left.frame;
        [_preview moveX:-.16 y:-.07 pan:NO];
        [_preview moveX:.08 y:-.04 pan:YES];
        [_preview zoom:1.6];
        break;
    case 1:
        [self save:rep name:@"moved.png"];
        _tabs.selectedSegment = 2;
        _canvas.choose(4);
        _canvas.choose(12);
        if (_view.selectedSegment != 1 || !NSEqualRects(_savedFrame, _left.frame) ||
            _tabs.selectedSegment != 2)
            exit(5);
        break;
    case 2:
        [self save:rep name:@"wisps.png"];
        _view.selectedSegment = 0;
        [self change:_view];
        _savedFrame = _left.frame;
        _canvas.choose(16);
        if (_view.selectedSegment != 0 || !NSEqualRects(_savedFrame, _left.frame))
            exit(6);
        break;
    case 3:
        if (!_right.image || !_disneyRows.count)
            exit(7);
        [self save:rep name:@"returned.png"];
        [self capture:@"compare.png"];
        _tabs.selectedSegment = 0;
        _canvas.choose(0);
        if (!_rows.count || !_left.image || _right.hidden)
            exit(8);
        [self capture:@"points.png"];
        _canvas.choose(2);
        [_preview reset:nil];
        break;
    case 4:
        [self save:rep name:@"procedural.png"];
        _style.selectedSegment = 1;
        [self change:_style];
        _canvas.choose(9);
        _output.selectedSegment = 1;
        [self change:_output];
        break;
    case 5:
        if (![_stage.lastPathComponent isEqual:@"body.vdb"])
            exit(9);
        [self save:rep name:@"body-slice.png"];
        _style.selectedSegment = 0;
        _canvas.choose(16);
        break;
    case 6:
        [self save:rep name:@"reset.png"];
        _style.selectedSegment = 1;
        _output.selectedSegment = 0;
        _nextNode = 2;
        [[fallthrough]];
    default:
        while (_nextNode < 28) {
            NSString *current = _stage;
            _canvas.choose(_nextNode++);
            if (_right.hidden || !NSEqualRects(_savedFrame, _left.frame))
                exit(10);
            if (_stage && ![_stage isEqual:current])
                return;
        }
        NSLog(@"Graph checks passed");
        exit(0);
    }
}
@end
