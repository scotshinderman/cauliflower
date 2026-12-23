#import "Network.hpp"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "Basic.hpp"
#include "Bitmap.hpp"
#import "HeroWindow.hpp"
#import "NetworkPrivate.hpp"
#import "NetworkTest.hpp"
#include "NetworkVolume.hpp"
#import "SeedRun.hpp"
#include <algorithm>

using cloud::ui::bitmap;
using cloud::ui::picture;
using namespace network::theme;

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

@implementation NetworkWindow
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
    _previousLaunch = [NSProcessInfo.processInfo.arguments containsObject:@"--compare-previous"];
    _traceLaunch = [NSProcessInfo.processInfo.arguments containsObject:@"--compare-trace"];
    _pairedLaunch = _traceLaunch || _previousLaunch ||
                    [NSProcessInfo.processInfo.arguments containsObject:@"--compare-houdini"];
    _test = [NetworkTest testForWindow:self];
    _lastRun = (_test || (_pairedLaunch && !_traceLaunch)) ? @"42" : SeedRun.defaultRun;
    // A run ID selects a saved folder. Its settings.json fills the editors.
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    NSUInteger saved = [args indexOfObject:@"--saved-run"];
    if (saved != NSNotFound && saved+1 < args.count) {
        NSString *key = args[saved+1];
        if ([SeedRun ready:key])
            _lastRun = key;
        else
            [_test fail:[@"No complete saved run named " stringByAppendingString:key]];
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
    _activeRoot = [SeedRun rootForRun:_lastRun];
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
        [NSTextField textFieldWithString:[self seedText]];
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
    _job = [self label:[@"Seed " stringByAppendingString:_lastRun] size:12];
    _job.textColor = teal();
    _cook = [SeedRun new];
    _cook.progress = ^(NSString *label) {
      [weak progress:label];
    };
    _cook.finished = ^(NSString *run, NSString *error) {
      [weak cooked:run error:error];
    };
    _preview = [[HeroPreview alloc] initWithQueue:queue status:_status testing:_test != nil];
    _traceControls = [_preview traceControls];
    [_root addSubview:_traceControls];
    if (_traceLaunch) [_preview setTraceSamples:_test ? 8 : 128];
    _preview.completed = ^(NSBitmapImageRep *rep, NSArray *rows, NSString *path) {
      [weak rendered:rep rows:rows path:path];
    };
    _preview.failed = ^(NSString *error) {
      NetworkWindow *window = weak;
      if (window)
          [window->_test fail:error];
    };
    _reset = [NSButton buttonWithTitle:@"Reset" target:_preview action:@selector(reset:)];
    _reset.keyEquivalent = @"0";
    _reset.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    [_root addSubview:_reset];
    _animate = [NSButton buttonWithTitle:@"Animate…" target:self action:@selector(animate:)];
    _animate.toolTip = @"Evolve HERO_CLOUD with the cloud solver and save an MP4 with this camera and lighting";
    [_root addSubview:_animate];
    _movie = [MovieRun new];
    _movie.progress = ^(NSString *label) {
      [weak progress:label];
    };
    _movie.finished = ^(NSURL *movie, NSString *error) {
      [weak recorded:movie error:error];
    };
    _reference = [[HeroPreview alloc] initWithQueue:queue
                                             status:_referenceStatus
                                            testing:_test != nil];
    [_preview linkCameraTo:_reference];
    _reference.failed = _preview.failed;
    _reference.completed = ^(NSBitmapImageRep *rep, NSArray *, NSString *) {
      NetworkWindow *window = weak;
      if (window)
          [window->_test renderedReference:rep];
    };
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
    if (!_test) {
        [_window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
    }
    if (!_basis.selectedSegment && ![SeedRun ready:_lastRun]) {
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
    if (!_cook.running && !_movie.running)
        return NO;
    _quitting = YES;
    [_cook cancel];
    [_movie cancel];
    return YES;
}
- (void)purgeStages {
    [_preview purgeStages];
}
- (void)windowWillClose:(NSNotification *)note {
    [self purgeStages];
    [_cook cancel];
    [_movie cancel];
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
    NSArray *values = [SeedRun settings:_lastRun].values;
    _fields = [NSMutableArray array];
    _labels = [NSMutableArray array];
    for (NSUInteger i = 0; i < SeedFieldCount; i++) {
        auto label = [self label:@(seedFields[i].label) size:12];
        [_labels addObject:label];
        auto f = [NSTextField textFieldWithString:values[i]];
        f.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
        [(NSTextFieldCell *)f.cell setSendsActionOnEndEditing:NO];
        f.target = self;
        f.action = @selector(startSeed:);
        f.toolTip = [self hint:i];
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
    NSArray *values = [SeedSettings standard:0].values;
    for (NSUInteger j = 0; j < SeedFieldCount; j++)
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
    for (NSUInteger j = 0; j < SeedFieldCount; j++) {
        auto f = _fields[j], label = _labels[j];
        label.hidden = f.hidden = !edit || (j < ShapeFieldCount) != (_canvas.selected == 0);
        f.enabled = !_cook.running && !_movie.running;
        NSUInteger k = j < ShapeFieldCount ? j : j - ShapeFieldCount;
        CGFloat x = box.origin.x + col * (k % 3), y = box.origin.y + 26 * (k / 3);
        label.frame = NSMakeRect(x, y + 3, 87, 20);
        f.frame = NSMakeRect(x + 88, y, col - 98, 23);
    }
    CGFloat x = box.origin.x, y = box.origin.y + 78;
    _apply.hidden = _defaults.hidden = _result.hidden = !edit;
    _apply.enabled = _defaults.enabled = !_cook.running && !_movie.running;
    _apply.frame = NSMakeRect(x, y, 160, 28);
    _defaults.frame = NSMakeRect(x + 164, y, 130, 28);
    _result.frame = NSMakeRect(x + 298, y, 173, 28);
}
- (NSString *)hint:(NSUInteger)i {
    const auto &p = seedFields[i];
    if (p.hint)
        return @(p.hint);
    return [NSString
        stringWithFormat:@"%@%@ to %@", p.whole ? @"Integer  " : @"", @(p.low), @(p.high)];
}
// The seed number typed by the user, without a variant suffix.
- (NSString *)seedText {
    return @([SeedRun settings:_lastRun].seed).stringValue;
}
// nil after pointing out the first invalid field.
- (SeedSettings *)editedSettings {
    NSMutableArray<NSNumber *> *values = [NSMutableArray array];
    for (NSUInteger j = 0; j < SeedFieldCount; j++) {
        auto f = _fields[j];
        NSScanner *scan = [NSScanner scannerWithString:f.stringValue];
        double n;
        BOOL order = j == MaxRadius;
        if (![scan scanDouble:&n] || !scan.isAtEnd || ![SeedSettings accepts:n field:j] ||
            (order && n < [values[MinRadius] doubleValue])) {
            _tabs.selectedSegment = 1;
            [self select:j < ShapeFieldCount ? 0 : 1];
            _info.stringValue =
                [NSString stringWithFormat:@"%@  ·  %@", _labels[j].stringValue,
                                           order ? @"Must be at least Min radius and at most 4"
                                                 : [self hint:j]];
            _info.textColor = amber();
            [f selectText:nil];
            return nil;
        }
        [values addObject:@(n)];
    }
    return [SeedSettings seed:uint32_t(_seedField.stringValue.longLongValue) numbers:values];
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
    CGFloat used = _reset.hidden ? 0 : _output.hidden ? 80 : 200;
    _animate.frame = NSMakeRect(x + width - used - 100, 80, 100, 28);
    _a.frame = NSMakeRect(x, 86, MAX(1, width - used - 104), 20);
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
// The button cancels while a movie is running.
- (void)animate:(id)sender {
    if (_movie.running) {
        [_movie cancel];
        _job.stringValue = @"Cancelling…";
        return;
    }
    auto panel = [NSSavePanel savePanel];
    auto options = [[MovieOptions alloc] initWithShot:[_preview shot]];
    panel.title = @"Animate HERO_CLOUD";
    panel.nameFieldStringValue = [NSString
        stringWithFormat:@"%@.mp4", _basis.selectedSegment ? @"calibrated" : [@"seed-" stringByAppendingString:_lastRun]];
    panel.allowedContentTypes = @[ UTTypeMPEG4Movie ];
    panel.accessoryView = options;
    [panel beginSheetModalForWindow:_window
                  completionHandler:^(NSModalResponse response) {
                    if (response == NSModalResponseOK)
                        [self record:options.shot to:panel.URL];
                  }];
}
// Generation and animation both need most of the GPU's memory.
- (void)record:(cloud::Animation)shot to:(NSURL *)movie {
    if (_movie.running || _cook.running)
        return;
    _basis.enabled = _seedField.enabled = _generate.enabled = NO;
    _animate.title = @"Cancel";
    [_movie start:[self heroPath] preview:_preview shot:shot to:movie];
    [self layoutEditor];
}
- (void)recorded:(NSURL *)movie error:(NSString *)error {
    if (_quitting) {
        [NSApp replyToApplicationShouldTerminate:YES];
        return;
    }
    _basis.enabled = YES;
    _seedField.enabled = _generate.enabled = _basis.selectedSegment == 0;
    _animate.title = @"Animate…";
    _job.stringValue = error ?: [@"Saved " stringByAppendingString:movie.lastPathComponent];
    _job.toolTip = error ?: movie.path;
    [self layoutEditor];
    if (_test)
        [_test recorded:movie error:error];
    else if (!error)
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[ movie ]];
}
- (void)startSeed:(id)sender {
    if (_movie.running)
        return;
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
    SeedSettings *settings = [self editedSettings];
    if (!settings)
        return;
    if ([self editingNode])
        [self inspector];
    _basis.selectedSegment = 0;
    _basis.enabled = _seedField.enabled = _animate.enabled = NO;
    _generate.title = @"Cancel";
    [_cook start:settings previous:_lastRun];
    [self layoutEditor];
}
- (void)basisChanged:(id)sender {
    if (_basis.selectedSegment == 0) {
        _seedField.enabled = _generate.enabled = YES;
        _seedField.stringValue = [self seedText];
        if ([SeedRun ready:_lastRun]) {
            _activeRoot = [SeedRun rootForRun:_lastRun];
            _job.stringValue = [@"Seed " stringByAppendingString:_lastRun];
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
- (void)cooked:(NSString *)run error:(NSString *)error {
    if (_quitting) {
        [NSApp replyToApplicationShouldTerminate:YES];
        return;
    }
    _basis.enabled = _animate.enabled = YES;
    _generate.title = @"Generate";
    if (error) {
        _basis.selectedSegment = [_activeRoot isEqual:SeedRun.study] ? 1 : 0;
        _job.stringValue = error;
        _job.toolTip = error;
        if ([error isEqual:@"Cancelled"])
            _seedField.stringValue = [self seedText];
        [_test fail:error];
    } else {
        _lastRun = run;
        _seedField.stringValue = [self seedText];
        _activeRoot = [SeedRun rootForRun:run];
        _job.stringValue = [@"Seed " stringByAppendingString:_lastRun];
        _job.toolTip = nil;
        if (!_test)
            [NSUserDefaults.standardUserDefaults setObject:run forKey:@"BillowySeed"];
        if ([_test cooked]) {
            // The test selected the next node.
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
    _animate.hidden = disney;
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
        _a.stringValue = [NSString stringWithFormat:@"%@   ·   Sparse Metal %@",name,_lastRun];
        if ([name isEqual:@"vdbfromparticles1"])
            detail = @"Particle fog · Sparse Metal rasterization";
    } else if (file && [file hasPrefix:[SeedRun.study stringByAppendingString:@"/native/"]])
        _a.stringValue =
            [NSString stringWithFormat:@"%@   ·   Native %@", name, _lastRun];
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
    [_test rendered:rep];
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
              cloud::Renderer gpu;
              auto result = network::render(path.fileSystemRepresentation, true, gpu);
              auto shaded = bitmap(result.shaded), slice = bitmap(result.slice);
              auto rows = [NSMutableArray array];
              for (auto &[k, v] : result.attributes)
                  [rows addObject:@[ text(k), text(v) ]];
              [self->_test save:shaded name:@"disney.png"];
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
                [self->_test fail:msg];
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
        [directory isEqual:previous] ? @"shape3.points" : ([SeedRun settings:_lastRun].shapeFile ?: @"shape3.points");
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
                [self->_test fail:msg];
              });
          }
      }
    });
}
@end
