#import "NetworkTesting.hpp"
#include "Basic.hpp"
#include "NetworkVolume.hpp"
#import "NetworkStage.hpp"
#include "SeedParameters.hpp"
#import "UIHelpers.hpp"
#include <algorithm>

@interface NetworkRoot : NSView
@end
@implementation NetworkRoot
- (BOOL)isFlipped {
    return YES;
}
- (void)drawRect:(NSRect)r {
    [cahokia_ui::srgbColor(.105, .12, .15) setFill];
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
    _a.textColor = cahokia_ui::tealColor();
    _b = [self label:@"Disney   /   Half resolution" size:13];
    _b.textColor = cahokia_ui::amberColor();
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
        if (cloud::SeedParameters::parseKey(key.UTF8String) && [SeedRun ready:key])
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
    _referenceStatus.textColor = cahokia_ui::amberColor();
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
    _job.textColor = cahokia_ui::tealColor();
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
      NetworkWindow *strong = weak;
      if (!strong)
          return;
      if (getenv("CAHOKIA_NETWORK_TEST"))
          exit(2);
      strong->_status.stringValue = error ?: @"Render failed";
      strong->_status.toolTip = error;
    };
    _reset = [NSButton buttonWithTitle:@"Reset" target:_preview action:@selector(reset:)];
    _reset.keyEquivalent = @"0";
    _reset.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    [_root addSubview:_reset];
    _reference = [[HeroPreview alloc] initWithQueue:queue
                                             status:_referenceStatus
                                            testing:_test != nil];
    [_preview linkCameraTo:_reference];
    _reference.failed = ^(NSString *error) {
      NetworkWindow *strong = weak;
      if (!strong)
          return;
      if (getenv("CAHOKIA_NETWORK_TEST"))
          exit(2);
      strong->_referenceStatus.stringValue = error ?: @"Reference render failed";
      strong->_referenceStatus.toolTip = error;
    };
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
        img.layer.backgroundColor = cahokia_ui::srgbColor(.055, .067, .09).CGColor;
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
    const auto &specs = cloud::SeedParameters::specs();
    NSArray *values = [SeedRun parameters:_lastSeed];
    _fields = [NSMutableArray array];
    _labels = [NSMutableArray array];
    for (NSUInteger i = 0; i < specs.size(); i++) {
        auto label = [self label:[NSString stringWithUTF8String:specs[i].label] size:12];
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
    const auto &p = cloud::SeedParameters::specs()[i];
    if (p.customHint)
        return [NSString stringWithUTF8String:p.customHint];
    return [NSString
        stringWithFormat:@"%@%@ to %@", p.whole ? @"Integer  " : @"", @(p.low), @(p.high)];
}
- (NSString *)runKey {
    const auto &specs = cloud::SeedParameters::specs();
    NSMutableArray *values = [NSMutableArray arrayWithCapacity:specs.size()];
    for (int j = 0; j < (int)specs.size(); j++) {
        auto f = _fields[j];
        NSScanner *scan = [NSScanner scannerWithString:f.stringValue];
        const auto &p = specs[j];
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
            _info.textColor = cahokia_ui::amberColor();
            [f selectText:nil];
            return nil;
        }
        NSString *value = p.whole ? @((long long)n).stringValue : @((float)n).stringValue;
        [values addObject:value];
    }
    NSString *candidate = [NSString
        stringWithFormat:@"%@,%@", _seedField.stringValue, [values componentsJoinedByString:@","]];
    auto parsed = cloud::SeedParameters::parseKey(candidate.UTF8String);
    return parsed ? [NSString stringWithUTF8String:parsed->toKey().c_str()] : nil;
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
    _traceControls.frame = NSMakeRect(x+r-312,h-37,219,28);
    _status.frame = NSMakeRect(x, h - 31, r - 317, 20);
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
    return cahokia_ui::resolveStageFile(name, source, SeedRun.study, _previousRun, capture,
                                        _output.selectedSegment == 1, detail);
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
    _a.textColor = disney ? cahokia_ui::amberColor() : cahokia_ui::tealColor();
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
              auto shaded = cahokia_ui::bitmapFromImage(result.shaded),
                   slice = cahokia_ui::bitmapFromImage(result.slice);
              auto rows = [NSMutableArray array];
              for (auto &[k, v] : result.attributes)
                  [rows addObject:@[ text(k), text(v) ]];
              if (self->_test)
                  [self save:shaded name:@"disney.png"];
              dispatch_async(dispatch_get_main_queue(), ^{
                self->_disneyImages[0] = cahokia_ui::pictureFromBitmap(shaded);
                self->_disneyImages[1] = cahokia_ui::pictureFromBitmap(slice);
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
                  auto rep = cahokia_ui::bitmapFromImage(basic::spheres(pts, false));
                  // References are optional. A missing or damaged comparison
                  // must never prevent display of the native particle stream.
                  auto optionalImage = [](NSString *file) -> NSBitmapImageRep * {
                      if (!file || ![NSFileManager.defaultManager isReadableFileAtPath:file])
                          return nil;
                      try {
                          return cahokia_ui::bitmapFromImage(basic::spheres(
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
                    if (![self->_run isEqualToString:directory])
                        return;
                    self->_particles[j] = cahokia_ui::pictureFromBitmap(rep);
                    self->_pointRows[j] = rows;
                    self->_referencePoints[j] = ref ? cahokia_ui::pictureFromBitmap(ref) : nil;
                    self->_previousPoints[j] = prior ? cahokia_ui::pictureFromBitmap(prior) : nil;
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
@end
