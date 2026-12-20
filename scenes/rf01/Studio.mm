#include "Studio.hpp"
#include "DensityIO.hpp"
#include "Deck.hpp"
#include "Movie.hpp"
#include <atomic>
#include <algorithm>
#include <cmath>

static NSString *clockText(int t) {
    return [NSString stringWithFormat:@"%02d:%02d:%02d", t / 3600, t / 60 % 60, t % 60];
}
static NSString *rootDir() { return NSBundle.mainBundle.bundlePath.stringByDeletingLastPathComponent; }
static NSString *folder() {
    return [rootDir() stringByAppendingPathComponent:@"volumes"];
}
static NSArray<NSNumber *> *available() {
    NSMutableArray *result = [NSMutableArray array];
    NSString *dir = folder();
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
        if (![name.pathExtension isEqual:@"lwc"])
            continue;
        NSDictionary *attr =
            [NSFileManager.defaultManager attributesOfItemAtPath:[dir stringByAppendingPathComponent:name]
                                                           error:nil];
        if ([attr fileSize] == 192 * 192 * 300 * 4)
            [result addObject:@(name.intValue)];
    }
    return [result sortedArrayUsingSelector:@selector(compare:)];
}
static NSData *loadField(int index, int t, NSDictionary *live) {
    NSData *raw = nil;
    if (index == 1 || index == 2) {
        id value = live[@(t)];
        raw = [value isKindOfClass:NSString.class]
                  ? readDensity(value)
                  : [value decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZFSE error:nil];
    } else {
        raw = [NSData
            dataWithContentsOfFile:[folder()
                                       stringByAppendingPathComponent:[NSString
                                                                          stringWithFormat:@"%d.lwc", t]]];
    }
    if (!raw)
        throw std::runtime_error("Cannot read liquid volume");
    return raw;
}

@interface Studio () {
    NSImageView *picture;
    NSTextField *caption, *message, *clockLabel;
    NSPopUpButton *source, *quality, *width, *rate, *first, *last;
    NSButton *exportButton, *cancelButton, *save, *filter, *defaults;
    NSProgressIndicator *progress;
    NSSlider *timeBar;
    NSMutableArray<NSSlider *> *knobs;
    NSMutableArray<NSTextField *> *readouts;
    NSMutableDictionary<NSNumber *, id> *archive;
    NSDictionary<NSNumber *, NSString *> *opened;
    NSButton *openRecording;
    int openedWidth;
    BOOL liveBomex, openedBomex, liveCompact, openedCompact;
    NSTextField *angleLabel, *widthLabel;
    NSArray<NSNumber *> *times;
    int liveWidth;
    BOOL exporting;
    std::atomic<unsigned> generation;
    dispatch_queue_t queue;
    std::unique_ptr<DeckRenderer> renderer;
    NSBitmapImageRep *latest;
}
@end
@implementation Studio
- (instancetype)init {
    if ((self = [super initWithWindow:nil])) {
        queue = dispatch_queue_create("cloud.render", DISPATCH_QUEUE_SERIAL);
        archive = [NSMutableDictionary dictionary];
        liveWidth = 192;
    }
    return self;
}
- (void)loadWindow {
    auto w =
        [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1110, 660)
                                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                      backing:NSBackingStoreBuffered
                                        defer:NO];
    w.contentMinSize = NSMakeSize(1110, 660);
    w.title = @"RF01   •   Volume renderer";
    w.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    w.releasedWhenClosed = NO;
    w.delegate = self;
    NSView *v = w.contentView;
    auto add = [&](NSView *obj, int x, int y, int len, int height) {
        obj.frame = NSMakeRect(x, y, len, height);
        obj.autoresizingMask = x >= 798 ? NSViewMinXMargin | NSViewMinYMargin : NSViewMinYMargin;
        [v addSubview:obj];
    };
    auto label = [&](NSString *s, int x, int y, int len) {
        auto t = [NSTextField labelWithString:s];
        add(t, x, y, len, 21);
        return t;
    };
    auto button = [&](NSString *name, SEL action, int x, int y, int len) {
        auto b = [NSButton buttonWithTitle:name target:self action:action];
        add(b, x, y, len, 30);
        return b;
    };
    auto popup = [&](NSArray *names, int x, int y, int len, SEL sel) {
        auto p = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        [p addItemsWithTitles:names];
        p.target = self;
        p.action = sel;
        add(p, x, y, len, 28);
        return p;
    };
    source = popup(
        @[
            @"RF01   /   Inversion cooling", @"Live simulation", @"Disk recording" ],
        20, 607, 246, @selector(switchSource:));
    openRecording = button(@"Open run…", @selector(openRun:), 270, 606, 120);
    caption = label(@"", 400, 608, 387);
    defaults = button(@"Reset", @selector(reset:), 994, 607, 94);
    label(@"Camera & light", 808, 610, 154).font = [NSFont boldSystemFontOfSize:15];
    picture = [NSImageView new];
    picture.imageScaling = NSImageScaleProportionallyUpOrDown;
    add(picture, 20, 145, 760, 445);
    picture.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    timeBar = [NSSlider sliderWithValue:0 minValue:0 maxValue:1 target:self action:@selector(scrub:)];
    add(timeBar, 22, 108, 650, 25);
    timeBar.autoresizingMask = NSViewWidthSizable;
    clockLabel = label(@"", 688, 110, 94);
    clockLabel.autoresizingMask = NSViewMinXMargin;
    clockLabel.font = [NSFont monospacedDigitSystemFontOfSize:14 weight:NSFontWeightMedium];
    progress = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    progress.indeterminate = NO;
    add(progress, 23, 82, 754, 12);
    progress.autoresizingMask = NSViewWidthSizable;
    message = label(@"", 23, 33, 475);
    message.autoresizingMask = NSViewWidthSizable;
    cancelButton = button(@"Cancel", @selector(cancel:), 532, 27, 100);
    cancelButton.autoresizingMask = NSViewMinXMargin;
    save = button(@"Save PNG…", @selector(save:), 639, 27, 142);
    save.autoresizingMask = NSViewMinXMargin;
    knobs = [NSMutableArray array];
    readouts = [NSMutableArray array];
    NSArray *labels = @[
        @"View angle ↓", @"Heading", @"View width", @"Sun altitude", @"Sun azimuth", @"Exposure",
        @"Droplet radius", @"Asymmetry g", @"Max bounces"
    ];
    double lo[] = {0, -180, 600, 2, -180, -3, 5, 0, 1}, hi[] = {90, 180, 5000, 85, 180, 3, 24, .94, 128};
    for (int i = 0; i < 9; i++) {
        int y = 563 - i * 40;
        auto name = label(labels[i], 808, y, 135);
        if (i == 0) angleLabel = name;
        if (i == 2) widthLabel = name;
        auto r = label(@"", 963, y, 117);
        r.alignment = NSTextAlignmentRight;
        r.textColor = NSColor.systemTealColor;
        auto knob = [NSSlider sliderWithValue:lo[i]
                                     minValue:lo[i]
                                     maxValue:hi[i]
                                       target:self
                                       action:@selector(edited:)];
        knob.tag = i;
        knob.continuous = YES;
        add(knob, 806, y - 17, 277, 19);
        [knobs addObject:knob];
        [readouts addObject:r];
    }
    filter = [NSButton checkboxWithTitle:@"Reduce noise" target:self action:@selector(edited:)];
    add(filter, 808, 194, 180, 24);
    width = popup(@[ @"448", @"640", @"896", @"1280", @"1440", @"1920" ], 804, 155, 101, @selector(edited:));
    quality =
        popup(@[ @"16", @"64", @"128", @"256", @"512", @"1024", @"4096" ], 918, 155, 99, @selector(edited:));
    label(@"Width (px)", 808, 132, 104);
    label(@"Samples", 924, 132, 100);
    rate = popup(@[ @"4", @"8", @"15", @"24" ], 1020, 155, 70, nil);
    [rate selectItemAtIndex:1];
    label(@"fps", 1026, 132, 48);
    label(@"Movie range", 808, 105, 160);
    first = popup(@[], 805, 78, 137, nil);
    last = popup(@[], 948, 78, 138, nil);
    exportButton = button(@"Export MP4…", @selector(exportMovie:), 804, 26, 283);
    self.window = w;
    [w center];
}
- (void)beginLive:(int)n bomex:(BOOL)bm compact:(BOOL)compact {
    liveCompact = compact;
    liveBomex = bm;
    archive = [NSMutableDictionary dictionary];
    liveWidth = n;
    if (self.isWindowLoaded && source.indexOfSelectedItem == 1 && !exporting) {
        [self populate:0];
        [self reset:nil];
    }
}
- (void)openRun:(id)sender {
    auto panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.message = @"Choose a run folder with liquid density frames.";
    if ([panel runModal] != NSModalResponseOK)
        return;
    [self loadRun:panel.URL.path];
}
- (void)loadRun:(NSString *)dir {
    NSMutableDictionary *index = [NSMutableDictionary dictionary];
    NSData *data=[NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"run.json"]];
    id meta=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    BOOL bm=[meta isKindOfClass:NSDictionary.class] && [meta[@"case"] isEqual:@"BOMEX"];
    int n = 0;
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
        int sec = name.intValue;
        bool packed = bm && [name.pathExtension isEqual:@"lzfse"];
        bool sparse = [name.pathExtension isEqual:@"vdb"];
        bool numbered =
            sparse && [name hasPrefix:@"rf."] &&
            [name isEqual:[NSString stringWithFormat:@"rf.%04d.vdb", [name substringFromIndex:3].intValue]];
        if (sec < 0 ||
            (!numbered && ![name isEqual:[NSString stringWithFormat:sparse ? @"%d.vdb" : packed ? @"%d.lzfse" : @"%d.lwc", sec]]))
            continue;
        auto path = [dir stringByAppendingPathComponent:name];
        auto bytes = [[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] fileSize];
        int sizeN = packed ? 192 : bytes == 96 * 96 * 300 * 4 ? 96 : bytes == 192 * 192 * 300 * 4 ? 192 : 0;
        if (sparse) {
#ifdef RF01_VDB
            try {
                auto info = density::inspect(path.fileSystemRepresentation);
                if (!info.liquid)
                    continue;
                if (numbered && info.seconds < 0)
                    throw std::runtime_error("Missing RF01 simulation time.");
                if (info.seconds >= 0)
                    sec = info.seconds;
                if (n && bm != info.bomex)
                    throw std::runtime_error("Mixed atmospheric cases");
                bm = info.bomex;
                sizeN = info.width;
            } catch (const std::exception &e) {
                message.stringValue = @(e.what());
                return;
            }
#else
            message.stringValue = @"OpenVDB support is disabled in this build.";
            return;
#endif
        }
        if (!sizeN || (n && n != sizeN)) {
            message.stringValue = @"Invalid or mixed volume sizes.";
            return;
        }
        n = sizeN;
        if (sparse || !index[@(sec)])
            index[@(sec)] = path;
    }
    if (!n) {
        message.stringValue = @"No liquid density (.lwc or .vdb) frames in this folder.";
        return;
    }
    opened = index;
    openedBomex = bm;
    openedCompact = bm && fabs([meta[@"dx_m"] doubleValue]*n - 3200)<.1;
    openedWidth = n;
    [source selectItemAtIndex:2];
    [self populate:0];
    [self reset:nil];
}
- (void)appendVolume:(id)data at:(int)seconds {
    archive[@(seconds)] = data;
    if (!self.isWindowLoaded || !self.window.isVisible || source.indexOfSelectedItem != 1 || exporting)
        return;
    int current = timeBar.intValue;
    int a = int(first.indexOfSelectedItem), b = int(last.indexOfSelectedItem);
    BOOL follow = current >= int(times.count) - 1;
    [self populate:follow ? seconds : times[current].intValue];
    if (a >= 0)
        [first selectItemAtIndex:a];
    if (b >= 0 && b < int(archive.count) - 2)
        [last selectItemAtIndex:b];
    if (follow)
        [self request];
}
- (void)populate:(int)t {
    int k = int(source.indexOfSelectedItem);
    if (k == 1 || k == 2)
        times = [(k == 1 ? archive : opened).allKeys sortedArrayUsingSelector:@selector(compare:)];
    else
        times = available();
    if (!times)
        times = @[];
    [first removeAllItems];
    [last removeAllItems];
    int best = 0;
    for (int i = 0; i < int(times.count); i++) {
        int sec = times[i].intValue;
        if (abs(sec - t) < abs(times[best].intValue - t))
            best = i;
        [first addItemWithTitle:clockText(sec)];
        [last addItemWithTitle:clockText(sec)];
    }
    timeBar.maxValue = std::max(1, int(times.count) - 1);
    timeBar.intValue = best;
    timeBar.enabled = times.count > 1;
    exportButton.enabled = times.count > 1;
    if (!k && times.count) {
        [first selectItemWithTitle:clockText(2400)];
        [last selectItemWithTitle:clockText(5400)];
    } else if (times.count)
        [last selectItemAtIndex:times.count - 1];
    caption.stringValue = [NSString stringWithFormat:@"%@  %d² × 300    •    %lu volumes    •    %@",
                                                     [self isBomex] ? @"BOMEX" : @"RF01",
                                                     k == 1   ? liveWidth
                                                     : k == 2 ? openedWidth
                                                              : 192,
                                                     times.count,
                                                     k ? @"recorded times" : @"30 s from 40–90 min"];
    if (!times.count) {
        generation++;
        picture.image = nil;
        latest = nil;
        save.enabled = NO;
        clockLabel.stringValue = @"—";
        message.stringValue = k == 1 ? @"No liquid frames yet. Select Liquid density for disk runs."
                                     : @"Use Open run… to load liquid density frames.";
    }
}
- (void)present:(int)t live:(BOOL)useLive {
    if (!source)
        [self loadWindow];
    [self showWindow:nil];
    [self.window makeKeyAndOrderFront:nil];
    if (exporting)
        return;
    int index = useLive ? 1 : 0;
    BOOL reset = !knobs.firstObject.enabled || source.indexOfSelectedItem != index;
    [source selectItemAtIndex:index];
    [self populate:t];
    if (reset || !knobs[2].intValue || !readouts[2].stringValue.length)
        [self reset:nil];
    else
        [self request];
}
- (void)switchSource:(id)sender {
    int k = int(source.indexOfSelectedItem);
    [self populate:k == 1 ? 86400 : 2700];
    [self reset:nil];
}
- (void)reset:(id)sender {
    DeckSettings preset;
    if ([self isBomex]) preset.tradeWindView();
    double x[] = {preset.down, preset.heading, preset.span, preset.sunAlt, preset.sunAz, 0, 10, .85, 64};
    angleLabel.stringValue = preset.bomex ? @"Tilt (− up, + down)" : @"View angle ↓";
    widthLabel.stringValue = preset.bomex ? @"Width at 3 km" : @"View width";
    knobs[0].minValue = preset.bomex ? -85 : 5;
    for (int i = 0; i < 9; i++)
        knobs[i].doubleValue = x[i];
    [width selectItemWithTitle:@"896"];
    [quality selectItemWithTitle:@"128"];
    filter.state = NSControlStateValueOn;
    [self edited:nil];
}
- (BOOL)isBomex {
    return source.indexOfSelectedItem == 1 ? liveBomex : source.indexOfSelectedItem == 2 && openedBomex;
}
- (DeckSettings)settings {
    DeckSettings o;
    o.bomex = [self isBomex];
    o.compact = o.bomex && (source.indexOfSelectedItem == 1 ? liveCompact : openedCompact);
    o.down = knobs[0].floatValue;
    o.heading = knobs[1].floatValue;
    o.span = knobs[2].floatValue;
    o.sunAlt = knobs[3].floatValue;
    o.sunAz = knobs[4].floatValue;
    o.ev = knobs[5].floatValue;
    o.radius = knobs[6].floatValue;
    o.asymmetry = knobs[7].floatValue;
    o.bounces = knobs[8].intValue;
    o.width = width.titleOfSelectedItem.intValue;
    o.samples = quality.titleOfSelectedItem.intValue;
    o.filter = filter.state == NSControlStateValueOn;
    return o;
}
- (void)edited:(id)sender {
    NSArray *units =
        @[ @"%.1f°", @"%.1f°", @"%.0f m", @"%.1f°", @"%.1f°", @"%+.2f EV", @"%.1f µm", @"%.2f", @"%.0f" ];
    for (int i = 0; i < 9; i++) {
        if (i == 8)
            knobs[i].doubleValue = round(knobs[i].doubleValue);
        readouts[i].stringValue = [NSString stringWithFormat:units[i], knobs[i].doubleValue];
    }
    [self request];
}
- (void)scrub:(id)sender {
    [self request];
}
- (void)lock:(BOOL)locked {
    exporting = locked;
    for (NSControl *c in @[
             openRecording, source, timeBar, width, quality, rate, first, last, defaults, filter, exportButton
         ])
        c.enabled = !locked;
    for (NSControl *c in knobs)
        c.enabled = !locked;
}
- (void)cancel:(id)sender {
    generation++;
    message.stringValue = @"Cancelled";
    cancelButton.enabled = NO;
}
- (void)windowWillClose:(NSNotification *)note {
    [self cancel:nil];
}
- (void)request {
    if (exporting || !times.count)
        return;
    unsigned ticket = ++generation;
    int i = std::clamp(timeBar.intValue, 0, int(times.count) - 1);
    clockLabel.stringValue = clockText(times[i].intValue);
    message.stringValue = @"Preparing preview…";
    save.enabled = NO;
    cancelButton.enabled = YES;
    progress.doubleValue = 0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 90000000), dispatch_get_main_queue(), ^{
      if (self->generation == ticket)
          [self start:i end:i destination:nil];
    });
}
// Only immutable snapshots cross to the serial Metal queue. A newer request
// invalidates both the in-flight GPU work and any queued UI updates.
- (void)start:(int)i end:(int)end destination:(NSURL *)url {
    unsigned ticket = ++generation;
    auto opts = [self settings];
    int k = int(source.indexOfSelectedItem),
        n = k == 1   ? liveWidth
            : k == 2 ? openedWidth
                     : 192,
        fps = rate.titleOfSelectedItem.intValue;
    NSDictionary *fields = k == 1 ? [archive copy] : k == 2 ? opened : nil;
    NSArray<NSNumber *> *stamp = [times copy];
    if (url)
        [self lock:YES];
    cancelButton.enabled = YES;
    save.enabled = NO;
    progress.doubleValue = 0;
    dispatch_async(queue, ^{
      auto cancelled = [self, ticket]() { return self->generation != ticket; };
      NSString *failure = nil;
      try {
          if (!self->renderer)
              self->renderer = std::make_unique<DeckRenderer>([NSBundle.mainBundle pathForResource:@"deck"
                                                                                            ofType:@"metal"]);
          std::unique_ptr<Movie> movie;
          if (url)
              movie = std::make_unique<Movie>(url, opts.width, opts.width * 9 / 16, fps);
          for (int j = i; j <= end && !cancelled(); j++)
              @autoreleasepool {
                  int sec = stamp[j].intValue;
                  auto publish = [=](NSBitmapImageRep *bmp, int spp) {
                      dispatch_async(dispatch_get_main_queue(), ^{
                        if (cancelled())
                            return;
                        auto img = [[NSImage alloc] initWithSize:bmp.size];
                        [img addRepresentation:bmp];
                        self->picture.image = img;
                        self->latest = bmp;
                        self->timeBar.intValue = j;
                        self->clockLabel.stringValue = clockText(sec);
                        self->progress.doubleValue =
                            100. * (j - i + double(spp) / opts.samples) / (end - i + 1);
                        self->message.stringValue =
                            [NSString stringWithFormat:@"Frame %d of %d    •    %d / %d samples", j - i + 1,
                                                       end - i + 1, spp, opts.samples];
                      });
                  };
                  auto bmp = self->renderer->render(loadField(k, sec, fields), n, opts, cancelled, publish);
                  if (!bmp || cancelled())
                      break;
                  publish(bmp, opts.samples);
                  if (movie)
                      movie->append(bmp, cancelled);
              }
          if (movie && !cancelled())
              movie->finish();
      } catch (const std::exception &e) {
          failure = @(e.what());
      }
      dispatch_async(dispatch_get_main_queue(), ^{
        if (url) {
            [self lock:NO];
            if (k == 1)
                [self populate:stamp[self->timeBar.intValue].intValue];
        }
        if (cancelled())
            return;
        self->cancelButton.enabled = NO;
        self->save.enabled = !failure && self->latest;
        if (failure)
            self->message.stringValue = failure;
        else if (url)
            self->message.stringValue = [@"Saved " stringByAppendingString:url.lastPathComponent];
        if (getenv("RF_STUDIO_TEST")) {
            if (failure) {
                fprintf(stderr, "%s\n", failure.UTF8String);
                exit(2);
            }
            if (url)
                exit(0);
            [self start:i end:i + 1 destination:[NSURL fileURLWithPath:@(getenv("RF_STUDIO_TEST"))]];
        }
      });
    });
}
- (void)save:(id)sender {
    auto panel = [NSSavePanel savePanel];
    panel.nameFieldStringValue = @"Cloud.png";
    auto image = latest;
    [panel beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse r) {
                    if (r != NSModalResponseOK)
                        return;
                    NSData *png = [image representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                    if (![png writeToURL:panel.URL atomically:YES])
                        self->message.stringValue = @"Could not save PNG.";
                  }];
}
- (void)exportMovie:(id)sender {
    int a = int(first.indexOfSelectedItem), b = int(last.indexOfSelectedItem);
    if (a < 0 || b <= a) {
        message.stringValue = @"Choose an end time after the start.";
        return;
    }
    for (int j = a + 2; j <= b; j++)
        if (times[j].intValue - times[j - 1].intValue != times[a + 1].intValue - times[a].intValue) {
            message.stringValue = @"Uneven spacing. Select a continuous range, e.g. 40–90 min.";
            return;
        }
    auto panel = [NSSavePanel savePanel];
    panel.nameFieldStringValue = @"Cloud.mp4";
    [panel beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse r) {
                    if (r == NSModalResponseOK)
                        [self start:a end:b destination:panel.URL];
                  }];
}
- (void)smokeTest {
    if (!source)
        [self loadWindow];
    [self showWindow:nil];
    if (getenv("RF01_OPEN_RUN")) {
        [self loadRun:@(getenv("RF01_OPEN_RUN"))];
    } else {
        [source selectItemAtIndex:getenv("RF01_TEST") ? 1 : 0];
        [self switchSource:nil];
    }
    if (times.count < 2) {
        NSLog(@"missing volumes %ld %@", source.indexOfSelectedItem, times);
        exit(3);
    }
    [width selectItemAtIndex:0];
    [quality selectItemAtIndex:0];
    timeBar.intValue = 0;
    [self request];
}
@end
