#include "Commands.hpp"
#include "RecordingTest.hpp"
#include "Viewer.hpp"
#include "Studio.hpp"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <stdexcept>
#include <string>
// Recordings named on the command line. Any may be nil.
struct Saved {
    NSData *first, *second; // From RF01 solve. The second has 192 cells.
    NSString *batch;        // A folder from RF01 bomex, in place of the pair.
    NSString *reference, *deck, *volumes; // PNG frames and .lwc density.
};
@interface App : NSObject <NSApplicationDelegate> {
    Saved saved;
    NSWindow *window;
    Studio *studio;
    Canvas *canvas;
    NSSlider *slider;
    NSButton *play, *live, *loop, *contrast;
    NSSegmentedControl *views, *speed;
    NSTimer *timer;
    NSMutableArray<NSData *> *frames;
    NSArray<NSData *> *recording;
    BOOL playing, running, custom;
    RunConfig config;
    NSProgressIndicator *progress;
    NSString *title;
    std::atomic<bool> stop;
}
@end
@implementation App
- (instancetype)initWithSaved:(Saved)recordings {
    if ((self = [super init]))
        saved = recordings;
    return self;
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    return YES;
}
// The scrubber spans completed frames. The progress indicator spans model time.
- (void)show:(int)i {
    if (!frames.count)
        return;
    i = std::clamp(i, 0, int(frames.count) - 1);
    slider.maxValue = std::max(1, int(frames.count) - 1);
    slider.intValue = i;
    if (canvas.mode == 5 && (i < 80 || i > 180)) {
        views.selectedSegment = 4;
        [self selectView:nil];
    }
    canvas.index = custom ? int(*(const float *)frames[i].bytes) / 30 : i;
    if (custom && canvas.detail && canvas.index >= int(canvas.detail.length / sizeof(Fine)))
        canvas.index = int(canvas.detail.length / sizeof(Fine)) - 1;
    canvas.snapshotData = frames[i];
    canvas.needsDisplay = YES;
}
- (void)openStudio:(id)sender {
    if (playing)
        [self toggle:nil];
    int t = canvas.snapshotData ? int(*(const float *)canvas.snapshotData.bytes) : 0;
    [studio present:t live:custom];
}
- (void)toggle:(id)sender {
    playing = !playing;
    play.title = playing ? @"Pause" : @"Play";
}
- (void)changeRate:(id)sender {
    const double fps[] = {4, 8, 15};
    [timer invalidate];
    timer = [NSTimer scheduledTimerWithTimeInterval:1. / fps[speed.selectedSegment]
                                             target:self
                                           selector:@selector(tick:)
                                           userInfo:nil
                                            repeats:YES];
}
- (void)guideToggle:(NSButton *)button {
    canvas.showGuide = button.state == NSControlStateValueOn;
    [window invalidateCursorRectsForView:canvas];
    canvas.needsDisplay = YES;
}
- (void)selectView:(id)sender {
    canvas.mode = int(views.selectedSegment);
    if (canvas.mode == 5 && custom) {
        views.selectedSegment = 0;
        canvas.mode = 0;
    }
    if (canvas.mode == 5) {
        loop.state = NSControlStateValueOn;
        if (canvas.index < 80 || canvas.index > 180)
            [self show:80];
    }
    contrast.enabled = canvas.mode < 4 && canvas.mode != 1;
    [window invalidateCursorRectsForView:canvas];
    canvas.needsDisplay = YES;
}
- (void)selectLoop:(id)sender {
    if (loop.state == NSControlStateValueOn)
        [self show:80];
}
- (void)seek:(id)sender {
    if (slider.intValue < 80 || slider.intValue > 180)
        loop.state = NSControlStateValueOff;
    if (playing)
        [self toggle:nil];
    [self show:slider.intValue];
}
- (void)tick:(id)sender {
    if (!playing || !frames.count)
        return;
    int i = slider.intValue + 1;
    if (i >= int(frames.count) && running)
        return;
    if (!running && loop.state == NSControlStateValueOn && i > 180)
        i = 80;
    [self show:i % frames.count];
}
- (void)contrast:(NSButton *)sender {
    canvas.anomaly = sender.state == NSControlStateValueOn;
    canvas.needsDisplay = YES;
}
// State transitions: saved playback -> live integration -> completed or
// stopped playback -> saved playback. Only the main queue owns the timeline.
// The worker reads a frozen configuration and publishes immutable snapshots.
- (void)simulate:(id)sender {
    if (running) {
        stop = true;
        live.enabled = NO;
        live.title = @"Stopping…";
        return;
    }
    if (custom && recording.count) {
        frames = [recording mutableCopy];
        custom = NO;
        canvas.liveWidth = 0;
        canvas.bomex = canvas.compact = NO;
        views.hidden = !canvas.detail;
        if (views.segmentCount == 6)
            [views setEnabled:YES forSegment:5];
        progress.hidden = YES;
        window.title = title;
        [views setLabel:canvas.savedWidth == 192 ? @"Original" : @"35 m" forSegment:2];
        [self show:0];
        loop.enabled = frames.count >= 181;
        live.title = @"Run Metal…";
        return;
    }
    RunPanel *panel = [RunPanel new];
    if (![panel edit:&config])
        return;
    RunConfig c = config;
    progress.toolTip = [NSString
        stringWithFormat:
            @"Grid %g m, CFL %.2f, max dt %g s, ±%g K, heat %g, latent %g, top %g W/m², extra cooling %@",
            c.dx(), c.cfl, c.dt, c.amplitude, c.sensible, c.latent, c.top,
            c.inversion ? @"on" : @"off"];
    if (c.bomex)
        progress.toolTip = [NSString stringWithFormat:@"BOMEX • %.1f m • CFL %.2f • max dt %g s • prescribed surface fluxes", c.dx(), c.cfl, c.dt];
    if (c.disk)
        progress.toolTip = [progress.toolTip stringByAppendingFormat:@"\nRecording to %@", c.directory];
    custom = YES;
    canvas.liveWidth = c.width;
    canvas.bomex = c.bomex;
    canvas.compact = NO;
    views.hidden = !canvas.detail || c.bomex;
    if (views.segmentCount == 6)
        [views setEnabled:NO forSegment:5];
    loop.state = NSControlStateValueOff;
    loop.enabled = NO;
    running = YES;
    stop = false;
    live.title = @"Stop";
    progress.hidden = NO;
    progress.minValue = 0;
    progress.maxValue = c.end();
    progress.minValue = c.resume;
    progress.doubleValue = c.resume;
    window.title = c.bomex ? @"BOMEX   •   Compiling Metal…" : @"RF01   •   Compiling Metal…";
    [views setLabel:@"Live" forSegment:2];
    views.selectedSegment = 0;
    [self selectView:nil];
    if (!playing)
        [self toggle:nil];
    [studio beginLive:c.width bomex:c.bomex compact:NO];
    frames = [NSMutableArray array];
    canvas.snapshotData = nil;
    canvas.needsDisplay = YES;
    slider.maxValue = 1;
    slider.intValue = 0;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      @autoreleasepool {
          NSString *failure = nil;
          try {
              auto start = std::chrono::steady_clock::now();
              ::live(
                  c,
                  [self, c](NSData *data, int seconds, id volume) {
                      dispatch_async(dispatch_get_main_queue(), ^{
                        if (volume)
                            [self->studio appendVolume:volume at:seconds];
                        if (!data)
                            return;
                        [self->frames addObject:data];
                        if (self->frames.count == 1)
                            [self show:0];
                        if (getenv("RF01_TEST") && !getenv("RF01_COMPLETE") && self->frames.count == 2) {
                            if (getenv("RF_STUDIO_TEST")) {
                                [self->studio smokeTest];
                                return;
                            }
                            [self show:1];
                            [self->canvas display];
                            printf("Live %d t=%d LWP %.6f progress %.1f\n", c.width, seconds,
                                   ((const float *)data.bytes)[1], self->progress.doubleValue);
                            if (getenv("RF01_CHECK_FRAME")) {
                                NSString *p = @(getenv("RF01_CHECK_FRAME"));
                                NSData *ref = [NSData dataWithContentsOfFile:p];
                                if (ref.length < 2 * data.length ||
                                    memcmp((const char *)ref.bytes + data.length, data.bytes, data.length))
                                    exit(30);
                            }
                            exit(seconds == 30 && self->progress.doubleValue > 0 ? 0 : 15);
                        }
                        self->slider.maxValue = std::max(1, int(self->frames.count) - 1);
                      });
                      return !self->stop.load();
                  },
                  [self, c, start](float t) {
                      double elapsed =
                          std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
                      dispatch_async(dispatch_get_main_queue(), ^{
                        self->progress.doubleValue = t;
                        self->window.title = [NSString
                            stringWithFormat:
                                @"%@   •   %.1f m   •   %.1f / %d min   •   %.1f%%   •   %.1f s/frame avg",
                                c.bomex ? @"BOMEX" : @"RF01", c.dx(), t / 60, c.minutes,
                                100 * (t - c.resume) / (60 * c.minutes - c.resume),
                                30 * elapsed / (t - c.resume)];
                      });
                  },
                  &self->stop);
          } catch (const std::exception &e) {
              failure = [NSString stringWithUTF8String:e.what()];
          }
          dispatch_async(dispatch_get_main_queue(), ^{
            self->running = NO;
            self->live.enabled = YES;
            self->loop.enabled = !self->config.resume && self->frames.count >= 181;
            self->live.title = self->recording.count ? @"Replay saved" : @"Run Metal…";
            self->window.title = [NSString stringWithFormat:@"%@   •   %@   •   %.1f m   •   %lu frames", c.bomex ? @"BOMEX" : @"RF01",
                                                            failure             ? @"Failed"
                                                            : self->stop.load() ? @"Stopped"
                                                                                : @"Complete",
                                                            c.dx(), self->frames.count];
            if (!failure && getenv("RF01_COMPLETE")) {
                if (self->frames.count != 3 || self->progress.doubleValue != 60)
                    exit(31);
                [self simulate:nil];
                if (self->custom || self->frames.count != self->recording.count || !self->progress.hidden)
                    exit(32);
                printf("Custom one-minute run and saved playback restore passed\n");
                exit(0);
            }
            if (failure) {
                if (getenv("RF01_TEST")) {
                    NSLog(@"%@", failure);
                    exit(16);
                }
                NSAlert *a = [NSAlert new];
                a.messageText = failure;
                [a runModal];
                if (self->recording.count && !self->frames.count)
                    [self simulate:nil];
            }
          });
      }
    });
}
// Publish completed frame pairs only. Density stays on disk until rendered.
- (BOOL)openBomex:(NSString *)dir {
    NSString *file = [dir stringByAppendingPathComponent:@"plots.bin"];
    NSData *data = [NSData dataWithContentsOfFile:file options:NSDataReadingMappedIfSafe error:nil];
    NSMutableArray *plots = [NSMutableArray array];
    NSMutableDictionary *volumes = [NSMutableDictionary dictionary];
    NSData *json = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"run.json"]];
    id meta = json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:nil] : nil;
    if (![meta isKindOfClass:NSDictionary.class]) return NO;
    BOOL compact = fabs([meta[@"dx_m"] doubleValue]*192 - 3200)<.1;
    int interval = [meta[@"interval_s"] intValue];
    int previous = -1;
    for (NSUInteger pos = 0; pos + sizeof(Fine) <= data.length; pos += sizeof(Fine)) {
        const auto *f = (const Fine *)((const char *)data.bytes + pos);
        if (!std::isfinite(f->t) || f->t < 0 || f->t > 86400 || f->t != floorf(f->t) ||
            (previous >= 0 && f->t != previous + interval))
            return NO;
        int t = int(f->t);
        auto path = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%d.lzfse",t]];
        if (![NSFileManager.defaultManager fileExistsAtPath:path]) break;
        [plots addObject:[data subdataWithRange:NSMakeRange(pos,sizeof(Fine))]];
        volumes[@(t)] = path;
        previous = t;
    }
    if (!plots.count) return NO;
    frames = plots;
    canvas.bomex = YES;
    canvas.compact = compact;
    canvas.liveWidth = 192;
    views.hidden = YES;
    custom = YES;
    config = RunConfig{};
    config.bomex = true;
    config.minutes = 360;
    config.checkpoint = 1800;
    [studio beginLive:192 bomex:YES compact:compact];
    for (NSNumber *key in volumes)
        [studio appendVolume:volumes[key] at:key.intValue];
    window.title = [NSString stringWithFormat:@"BOMEX   •   %.1f m   •   %lu saved frames",[meta[@"dx_m"] doubleValue],frames.count];
    loop.state = NSControlStateValueOff;
    loop.enabled = interval == 30 && frames.count >= 181 && ((const Fine *)frames.firstObject.bytes)->t == 0;
    if (recording.count) live.title = @"Replay saved";
    [self show:int(frames.count/2)];
    return YES;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    if (getenv("RF01_RECORD_TEST")) {
        try {
            testRecording(@(getenv("RF01_RECORD_TEST")));
            exit(0);
        } catch (const std::exception &e) {
            fprintf(stderr, "%s\n", e.what());
            exit(37);
        }
    }
    frames = [NSMutableArray array];
    const int savedWidth = saved.first ? recordedWidth(saved.first) : 96;
    const NSUInteger size = frameBytes(savedWidth);
    for (NSUInteger i = 0; i + size <= saved.first.length; i += size)
        [frames addObject:[saved.first subdataWithRange:NSMakeRange(i, size)]];
    recording = [frames copy];
    NSData *detail = saved.second;
    if (!frames.count || detail.length != frames.count * sizeof(Fine))
        detail = nil;
    for (NSUInteger i = 0; detail && i < frames.count; i++)
        if (((const Fine *)detail.bytes)[i].t != *(const float *)frames[i].bytes)
            detail = nil;
    NSRect rect = NSMakeRect(0, 0, 1160, 720);
    window =
        [[NSWindow alloc] initWithContentRect:rect
                                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                              NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable
                                      backing:NSBackingStoreBuffered
                                        defer:NO];
    window.title = !detail             ? @"RF01   •   Stratocumulus"
                   : savedWidth == 192 ? @"RF01   •   Inversion cooling"
                                       : @"RF01   •   Resolution comparison";
    title = window.title;
    config.width = savedWidth;
    window.contentMinSize = NSMakeSize(960, 630);
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    canvas = [[Canvas alloc] initWithFrame:rect];
    canvas.savedWidth = savedWidth;
    window.contentView = canvas;
    play = [NSButton buttonWithTitle:@"Play" target:self action:@selector(toggle:)];
    play.frame = NSMakeRect(22, 13, 85, 32);
    [canvas addSubview:play];
    slider = [NSSlider sliderWithValue:0 minValue:0 maxValue:1 target:self action:@selector(seek:)];
    slider.frame = NSMakeRect(120, 18, 630, 22);
    slider.autoresizingMask = NSViewWidthSizable;
    [canvas addSubview:slider];
    studio = [Studio new];
    studio.volumes = saved.volumes;
    auto render = [NSButton buttonWithTitle:@"Render…" target:self action:@selector(openStudio:)];
    render.frame = NSMakeRect(760, 13, 112, 32);
    render.autoresizingMask = NSViewMinXMargin;
    [canvas addSubview:render];
    contrast = [NSButton checkboxWithTitle:@"Departure" target:self action:@selector(contrast:)];
    contrast.frame = NSMakeRect(885, 16, 112, 26);
    contrast.autoresizingMask = NSViewMinXMargin;
    [canvas addSubview:contrast];
    live = [NSButton buttonWithTitle:@"Run Metal…" target:self action:@selector(simulate:)];
    live.frame = NSMakeRect(1000, 13, 140, 32);
    live.autoresizingMask = NSViewMinXMargin;
    [canvas addSubview:live];
    progress = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(122, 7, 626, 8)];
    progress.indeterminate = NO;
    progress.hidden = YES;
    progress.controlSize = NSControlSizeSmall;
    progress.autoresizingMask = NSViewWidthSizable;
    progress.toolTip = @"Simulation progress. The slider above scrubs available frames.";
    [canvas addSubview:progress];
    canvas.detail = detail;
    auto guide = [NSButton checkboxWithTitle:@"Guide" target:self action:@selector(guideToggle:)];
    guide.frame = NSMakeRect(642, rect.size.height - 34, 80, 26);
    guide.autoresizingMask = NSViewMinYMargin;
    guide.toolTip = @"Drag on a map. Double-click to return to the saved section (teal marks). The recorded "
                    @"slice stays fixed.";
    guide.state = NSControlStateValueOn;
    canvas.guide = savedY;
    canvas.showGuide = YES;
    [canvas addSubview:guide];
    canvas.referenceDir = saved.reference;
    canvas.deckDir = saved.deck;
    BOOL hasRef = saved.reference && [[NSFileManager defaultManager]
        fileExistsAtPath:[canvas.referenceDir stringByAppendingPathComponent:@"0100.png"]];
    NSMutableArray *labels =
        [@[ @"Water path", @"Sections", savedWidth == 192 ? @"Original" : @"35 m", savedWidth == 192 ? @"Cooling" : @"17.5 m" ]
            mutableCopy];
    if (hasRef)
        [labels addObject:@"PyCLES"];
    BOOL deck =
        hasRef && detail && saved.deck &&
        [[NSFileManager defaultManager] fileExistsAtPath:[saved.deck stringByAppendingPathComponent:@"180.png"]];
    if (deck)
        [labels addObject:@"3D"];
    views = [NSSegmentedControl segmentedControlWithLabels:labels
                                              trackingMode:NSSegmentSwitchTrackingSelectOne
                                                    target:self
                                                    action:@selector(selectView:)];
    views.frame = NSMakeRect(26, rect.size.height - 34, 440, 26);
    views.autoresizingMask = NSViewMinYMargin;
    views.selectedSegment = 0;
    views.hidden = !detail;
    [canvas addSubview:views];
    loop = [NSButton checkboxWithTitle:@"Loop 40–90 min" target:self action:@selector(selectLoop:)];
    loop.frame = NSMakeRect(485, rect.size.height - 34, 160, 26);
    loop.autoresizingMask = NSViewMinYMargin;
    loop.enabled = frames.count >= 181;
    [canvas addSubview:loop];
    if (detail) {
        if (loop.enabled)
            loop.state = NSControlStateValueOn;
        if (hasRef) {
            views.selectedSegment = 4;
            [self selectView:nil];
        }
    }
    slider.toolTip = @"Scrub completed frames. Solver progress is shown below and in the title bar.";
    live.toolTip =
        @"Configure a new simulation. Stop keeps live frames. Replay saved restores the original pair.";
    [window center];
    [window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    speed = [NSSegmentedControl segmentedControlWithLabels:@[ @"4 fps", @"8 fps", @"15 fps" ]
                                              trackingMode:NSSegmentSwitchTrackingSelectOne
                                                    target:self
                                                    action:@selector(changeRate:)];
    speed.frame = NSMakeRect(rect.size.width - 230, rect.size.height - 34, 204, 26);
    speed.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    speed.selectedSegment = 1;
    speed.toolTip = @"15 fps plays the reference at its recorded speed";
    [canvas addSubview:speed];
    [self changeRate:nil];
    if (saved.batch) {
        if (![self openBomex:saved.batch]) {
            fprintf(stderr, "Expected a BOMEX batch directory with plots.bin and liquid frames.\n");
            exit(2);
        }
        if (getenv("BOMEX_PLOT")) {
            [self show:int(frames.count-1)];
            NSBitmapImageRep *rep = [canvas bitmapImageRepForCachingDisplayInRect:canvas.bounds];
            [canvas cacheDisplayInRect:canvas.bounds toBitmapImageRep:rep];
            BOOL ok = [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                writeToFile:@(getenv("BOMEX_PLOT")) atomically:YES];
            exit(ok ? 0 : 3);
        }
        [self toggle:nil];
        return;
    }
    if (getenv("RF01_TEST")) {
        [self testPlayback:deck];
        return;
    }
    if (getenv("RF_STUDIO_TEST")) {
        [studio smokeTest];
        return;
    }
    if (deck) {
        views.selectedSegment = 5;
        [self selectView:nil];
    }
    if (frames.count) {
        [self show:loop.state == NSControlStateValueOn ? 80 : int(frames.count / 2)];
        [self toggle:nil];
    } else
        [self simulate:nil];
}

// Exercised by the headless smoke test after the window has been built.
- (void)testPlayback:(BOOL)deck {
    if (frames.count < 2)
        exit(11);
    NSRect maps[3];
    int n = [canvas maps:maps];
    [canvas place:NSMakePoint(NSMidX(maps[n - 1]), NSMinY(maps[0]) + .25 * NSHeight(maps[0])) reset:NO];
    if (fabs(canvas.guide - .25) > .0001)
        exit(22);
    [canvas place:NSMakePoint(0, -50) reset:NO];
    if (canvas.guide != 0)
        exit(23);
    [canvas place:NSMakePoint(NSMidX(maps[0]), NSMidY(maps[0])) reset:YES];
    if (canvas.guide != savedY || canvas.dragging)
        exit(24);
    printf("Guide placement, drag and reset passed\n");
    [self show:0];
    [self toggle:nil];
    [self tick:nil];
    if (slider.intValue != 1)
        exit(12);
    slider.intValue = int(frames.count) - 1;
    [self seek:nil];
    if (playing || canvas.snapshotData != frames.lastObject)
        exit(13);
    contrast.state = NSControlStateValueOn;
    [self contrast:contrast];
    if (!canvas.anomaly)
        exit(14);
    if (getenv("RF01_PAIR")) {
        if (!canvas.detail || !loop.enabled)
            exit(17);
        if (getenv("RF01_REFERENCE")) {
            if (canvas.mode != 4 || views.segmentCount != (deck ? 6 : 5))
                exit(19);
            for (int i = 0; i <= 100; i++) {
                auto path = [canvas.referenceDir
                    stringByAppendingPathComponent:[NSString stringWithFormat:@"%04d.png", i]];
                if (![[NSImage alloc] initWithContentsOfFile:path].valid)
                    exit(20);
            }
            speed.selectedSegment = 2;
            [self changeRate:nil];
            if (fabs(timer.timeInterval - 1. / 15) > .00001)
                exit(21);
        }
        for (int i = 0; i < views.segmentCount; i++) {
            views.selectedSegment = i;
            [self selectView:nil];
            [canvas display];
        }
        loop.state = NSControlStateValueOn;
        [self show:180];
        [self toggle:nil];
        [self tick:nil];
        if (canvas.index != 80)
            exit(18);
        printf("Comparison and 40-90 loop passed\n");
    }
    if (getenv("RF01_DECK")) {
        if (!deck || canvas.mode != 5)
            exit(25);
        for (int i = 80; i <= 180; i++) {
            @autoreleasepool {
                auto path = [saved.deck
                    stringByAppendingPathComponent:[NSString stringWithFormat:@"%d.png", i]];
                if (![[NSImage alloc] initWithContentsOfFile:path].valid)
                    exit(26);
                [self show:i];
            }
        }
        [self tick:nil];
        if (canvas.index != 80 || canvas.mode != 5)
            exit(27);
        printf("Volume playback, 101 images and loop passed\n");
    }
    [canvas display];
    if (getenv("RF01_COMPLETE"))
        config.minutes = 1;
    if (getenv("RF01_COARSE"))
        config.width = 96;
    if (getenv("RF01_CUSTOM")) {
        config.inversion = true;
        config.dt = 2;
        config.cfl = .4f;
        config.top = 40;
        config.amplitude = .1f;
        config.latent = 90;
        config.sensible = 10;
    }
    [self simulate:nil];
    return;
}
@end

static Saved readSaved(const Arguments &args) {
    Saved saved{};
    const auto &words = args.words;
    if (words.size() > 2)
        throw std::runtime_error("RF01 view [BATCH | FIRST.bin [SECOND.bin]] [reference=DIR] [deck=DIR] [volumes=DIR]");
    auto folder = [&](const char *name, const std::string &path) {
        BOOL isFolder = NO;
        if (![NSFileManager.defaultManager fileExistsAtPath:@(path.c_str()) isDirectory:&isFolder] || !isFolder)
            throw std::runtime_error(std::string("Missing folder for ") + name + ": " + path);
        return @(path.c_str());
    };
    BOOL isFolder = NO;
    if (words.size() == 1 && [NSFileManager.defaultManager fileExistsAtPath:@(words[0].c_str()) isDirectory:&isFolder] &&
        isFolder)
        saved.batch = @(words[0].c_str());
    else
        for (size_t i = 0; i < words.size(); i++) {
            NSData *data = [NSData dataWithContentsOfFile:@(words[i].c_str()) options:NSDataReadingMappedIfSafe error:nil];
            const int width = recordedWidth(data);
            if (!width || (i == 1 && width != 192))
                throw std::runtime_error("Not a saved recording" + std::string(i ? " with 192 cells: " : ": ") + words[i]);
            (i ? saved.second : saved.first) = data;
        }
    if (args.has("reference"))
        saved.reference = folder("reference", args.text("reference"));
    if (args.has("deck"))
        saved.deck = folder("deck", args.text("deck"));
    if (args.has("volumes"))
        saved.volumes = folder("volumes", args.text("volumes"));
    return saved;
}
int commandView(int argc, char **argv) {
    @autoreleasepool {
        const Saved saved = readSaved(Arguments(argc, argv, {"reference", "deck", "volumes"}));
        [NSApplication sharedApplication];
        App *app = [[App alloc] initWithSaved:saved];
        NSApp.delegate = app;
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        NSMenu *menu = [NSMenu new];
        NSMenuItem *item = [NSMenuItem new];
        [menu addItem:item];
        item.submenu = [NSMenu new];
        [item.submenu addItemWithTitle:@"Quit RF01" action:@selector(terminate:) keyEquivalent:@"q"];
        NSApp.mainMenu = menu;
        [NSApp run];
    }
    return 0;
}
