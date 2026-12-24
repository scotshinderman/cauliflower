#include "Viewer.hpp"
#include "Checkpoint.hpp"
#include <algorithm>
#include <stdexcept>
@implementation RunPanel {
    NSPopUpButton *formatPicker;
    NSSegmentedControl *cases;
    NSTextField *domain;
    NSMutableArray<NSTextField *> *physics;
    NSButton *disk, *choose, *clear;
    NSTextField *folder, *start, *every, *period, *estimate, *state;
    NSMutableArray<NSButton *> *fields;
    NSString *destination;
    RunConfig initial;
}
- (void)update:(id)sender {
    BOOL active = disk.state == NSControlStateValueOn;
    for (NSControl *v in @[ choose, start, every, period ])
        v.enabled = active;
    int count = 0;
    for (NSButton *b in fields) {
        b.enabled = active;
        if (b.state == NSControlStateValueOn)
            count += __builtin_popcount(unsigned(b.tag));
    }

    formatPicker.enabled = active && count && formatPicker.numberOfItems > 1;
    bool sparse = count && formatPicker.indexOfSelectedItem == 1;
    if (!active) {
        estimate.stringValue = @"Live liquid frames stay in memory.";
        return;
    }
    int end = sliders[0].intValue * 60, first = start.intValue, interval = every.intValue,
        cp = period.intValue;
    if (first < 0 || first > end || interval < 1 || interval > 86400 || cp < 0 || cp > 86400 ||
        (!count && !cp)) {
        estimate.stringValue = @"Check the schedule and selected fields.";
        return;
    }
    int width = grid.selectedSegment ? 192 : 96;
    int span = end - first, skip = std::max(0, initial.resume - first);
    int captures = span / interval + 1 - (skip + interval - 1) / interval;
    int states = cp ? (span + cp - 1) / cp + 1 - (skip + cp - 1) / cp : 0;
    double gb = (double(captures) * count + 6. * states) * width * width * 300 * 4 / 1e9;
    estimate.stringValue =
        [NSString stringWithFormat:@"%d frames   •   %d checkpoints   •   %.2f GB%@", count ? captures : 0,
                                   states, gb, sparse ? @" raw" : @""];
}
- (void)controlTextDidChange:(NSNotification *)note {
    [self update:nil];
}
- (void)chooseFolder:(id)sender {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    p.canChooseDirectories = YES;
    p.canChooseFiles = NO;
    p.canCreateDirectories = YES;
    p.prompt = @"Choose folder";
    if (destination)
        p.directoryURL = [NSURL fileURLWithPath:destination];
    if ([p runModal] == NSModalResponseOK) {
        destination = p.URL.path;
        folder.stringValue = destination;
        folder.toolTip = destination;
        disk.state = NSControlStateValueOn;
        [self update:nil];
    }
}
- (void)applyState:(RunConfig)c {
    initial = c;
    BOOL locked = c.restart != nil;
    cases.selectedSegment = c.bomex ? 1 : 0;
    cases.enabled = grid.enabled = !locked;
    inversion.enabled = !locked && !c.bomex;
    [grid setLabel:c.bomex ? @"96²  •  66.7 m" : @"96²  •  35 m" forSegment:0];
    [grid setLabel:c.bomex ? @"192²  •  33.3 m" : @"192²  •  17.5 m" forSegment:1];
    domain.stringValue = c.bomex ? @"6.4 km square   •   300 levels at 10 m   •   WENO-9"
                                : @"3.36 km square   •   300 levels at 5 m   •   WENO-9";
    inversion.title = c.bomex ? @"Prescribed BOMEX forcing" : @"Extra cooling above the inversion";
    for (int j = 1; j < 7; j++)
        sliders[j].enabled = !locked && (!c.bomex || j < 4);
    sliders[0].minValue = c.resume / 60 + 1;
    sliders[0].maxValue = std::min(1440, std::max(c.bomex ? 360 : 120, c.resume / 60 + 120));
    clear.enabled = locked;
    state.stringValue =
        locked ? [NSString stringWithFormat:@"Resume at %02d:%02d:%02d   •   grid and physics locked",
                                            c.resume / 3600, c.resume / 60 % 60, c.resume % 60]
               : @"Fresh simulation from 00:00:00";
    state.toolTip = c.restart;
    start.stringValue = [NSString stringWithFormat:@"%d", c.first];
    every.stringValue = [NSString stringWithFormat:@"%d", c.interval];
    period.stringValue = [NSString stringWithFormat:@"%d", c.checkpoint];
    [formatPicker selectItemAtIndex:c.sparse ? 1 : 0];
    for (NSButton *b in fields)
        b.state = (c.fields & b.tag) ? NSControlStateValueOn : NSControlStateValueOff;
    [self fill:c];
    NSArray *names = c.bomex ? @[ @"Heat flux (K m/s)", @"Water flux (g/kg m/s)", @"Cooling (K/day)" ]
                             : @[ @"Sensible heat (W/m²)", @"Latent heat (W/m²)", @"Cloud-top flux (W/m²)" ];
    for (int j=0;j<3;j++) {
        physics[j].stringValue = names[j];
        if (c.bomex) values[j+4].stringValue = @[ @"0.008", @"0.052", @"−2" ][j];
    }
    [self update:nil];
}
- (void)restartFrom:(id)sender {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    p.prompt = @"Use checkpoint";
    p.message = @"Select an RF01 or BOMEX checkpoint (.rf01).";
    if (destination)
        p.directoryURL = [NSURL fileURLWithPath:destination];
    if ([p runModal] != NSModalResponseOK)
        return;
    try {
        auto c = rfio::inspect(p.URL.path);
        if (c.resume >= 86400)
            throw std::runtime_error("This checkpoint has reached the 24-hour limit.");
        if (!destination) {
            destination = p.URL.URLByDeletingLastPathComponent.path;
            folder.stringValue = destination;
            folder.toolTip = destination;
        }
        [self applyState:c];
    } catch (const std::exception &e) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @(e.what());
        [alert runModal];
    }
}

- (void)changed:(NSSlider *)s {
    int j = int(s.tag);
    double step[] = {1, .25, .01, .005, 1, 1, 1};
    s.doubleValue = round(s.doubleValue / step[j]) * step[j];
    values[j].stringValue = [NSString stringWithFormat:j == 3             ? @"%.3f"
                                                       : j == 1 || j == 2 ? @"%.2f"
                                                                          : @"%.0f",
                                                       s.doubleValue];
    if (j == 0)
        [self update:nil];
}
- (void)fill:(RunConfig)c {
    grid.selectedSegment = c.width == 96 ? 0 : 1;
    inversion.state = c.inversion ? NSControlStateValueOn : NSControlStateValueOff;
    double x[] = {double(c.minutes), c.dt, c.cfl, c.amplitude, c.sensible, c.latent, c.top};
    for (int i = 0; i < 7; i++) {
        sliders[i].doubleValue = x[i];
        [self changed:sliders[i]];
    }
}
- (void)reset:(id)sender {
    RunConfig c;
    c.bomex = cases.selectedSegment == 1;
    c.width = c.bomex ? 192 : 96;
    if (c.bomex) { c.minutes = 360; c.checkpoint = 1800; }
    [self applyState:c];
}
- (BOOL)edit:(RunConfig *)config {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Metal simulation";
    alert.informativeText = @"A new run replaces unsaved live frames. Existing recordings stay on disk.";
    [alert addButtonWithTitle:@"Start run"];
    [alert addButtonWithTitle:@"Cancel"];
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 858, 460)];
    auto textAt = [&](NSString *s, int x, int y, int w) {
        auto t = [NSTextField labelWithString:s];
        t.frame = NSMakeRect(x, y, w, 20);
        [v addSubview:t];
        return t;
    };
    textAt(@"Atmospheric case", 0, 428, 158);
    cases = [NSSegmentedControl segmentedControlWithLabels:@[ @"RF01  •  Deck", @"BOMEX  •  Cumulus" ]
                                             trackingMode:NSSegmentSwitchTrackingSelectOne
                                                   target:self action:@selector(reset:)];
    cases.frame = NSMakeRect(163, 424, 290, 29);
    [v addSubview:cases];
    textAt(@"Horizontal grid", 0, 331, 148);
    grid = [NSSegmentedControl segmentedControlWithLabels:@[ @"96²   •   35 m", @"192²   •   17.5 m" ]
                                             trackingMode:NSSegmentSwitchTrackingSelectOne
                                                   target:nil
                                                   action:nil];
    grid.frame = NSMakeRect(163, 328, 290, 28);
    [v addSubview:grid];
    domain = textAt(@"", 0, 302, 452);
    domain.textColor =
        NSColor.secondaryLabelColor;
    sliders = [NSMutableArray array];
    values = [NSMutableArray array];
    physics = [NSMutableArray array];
    NSArray *names = @[
        @"End time (min)", @"Max timestep (s)", @"CFL target", @"Initial noise (±K)", @"Sensible heat (W/m²)",
        @"Latent heat (W/m²)", @"Cloud-top flux (W/m²)"
    ];
    double lo[] = {1, .25, .2, 0, 0, 0, 0}, hi[] = {120, 4, .65, .2, 60, 250, 130};
    for (int j = 0; j < 7; j++) {
        int y = 267 - j * 33;
        auto label = textAt(names[j], 0, y, 163);
        if (j >= 4) [physics addObject:label];
        auto s = [NSSlider sliderWithValue:lo[j]
                                  minValue:lo[j]
                                  maxValue:hi[j]
                                    target:self
                                    action:@selector(changed:)];
        s.frame = NSMakeRect(165, y, 224, 21);
        s.tag = j;
        s.continuous = YES;
        [sliders addObject:s];
        [v addSubview:s];
        auto value = textAt(@"", 390, y, 62);
        value.alignment = NSTextAlignmentRight;
        value.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
        [values addObject:value];
    }
    inversion = [NSButton checkboxWithTitle:@"Extra cooling above the inversion" target:nil action:nil];
    inversion.frame = NSMakeRect(0, 26, 305, 26);
    [v addSubview:inversion];
    auto defaults = [NSButton buttonWithTitle:@"Reset defaults" target:self action:@selector(reset:)];
    defaults.frame = NSMakeRect(318, 24, 138, 30);
    [v addSubview:defaults];
    textAt(@"Plots every 30 simulated seconds. Stop keeps completed files.", 0, 0, 456).font =
        [NSFont systemFontOfSize:12];
    grid.target = self;
    grid.action = @selector(update:);
    int x = 495;
    auto add = [&](NSView *obj, int left, int bottom, int w, int h) {
        obj.frame = NSMakeRect(left, bottom, w, h);
        [v addSubview:obj];
    };
    auto divider = [NSBox new];
    divider.boxType = NSBoxSeparator;
    add(divider, 475, 0, 1, 412);
    auto restart = [NSButton buttonWithTitle:@"Restart from checkpoint…"
                                      target:self
                                      action:@selector(restartFrom:)];
    add(restart, 0, 384, 247, 30);
    clear = [NSButton buttonWithTitle:@"Start fresh" target:self action:@selector(reset:)];
    add(clear, 315, 384, 140, 30);
    state = textAt(@"", 0, 360, 455);
    state.textColor = NSColor.secondaryLabelColor;
    disk = [NSButton checkboxWithTitle:@"Record to disk" target:self action:@selector(update:)];
    disk.font = [NSFont boldSystemFontOfSize:14];
    add(disk, x, 387, 207, 26);
    disk.state = config->disk ? NSControlStateValueOn : NSControlStateValueOff;
    choose = [NSButton buttonWithTitle:@"Choose folder…" target:self action:@selector(chooseFolder:)];
    add(choose, x + 208, 384, 151, 30);
    destination = config->directory.stringByDeletingLastPathComponent;
    folder = textAt(destination ?: @"Each run creates a new subfolder.", x, 357, 357);
    folder.toolTip = destination;
    folder.lineBreakMode = NSLineBreakByTruncatingMiddle;
    folder.textColor = NSColor.secondaryLabelColor;
    textAt(@"3D fields", x, 324, 355).font = [NSFont boldSystemFontOfSize:13];
    NSArray *labels = @[
        @"Liquid density (render)", @"Velocity (U, V, W)", @"Liquid potential temp.", @"Total water",
        @"Liquid fraction"
    ];
    const int masks[] = {Liquid, Velocity, ThetaL, Qt, Ql};
    fields = [NSMutableArray array];
    for (int k = 0; k < 5; k++) {
        NSButton *b = [NSButton checkboxWithTitle:labels[k] target:self action:@selector(update:)];
        b.tag = masks[k];
        [fields addObject:b];
        int col = k % 2;
        add(b, x + col * 201, 294 - (k / 2) * 27, col ? 157 : 200, 24);
    }
    fields[1].toolTip = @"Save the staggered vel vector grid in m/s, or U, V, W files in raw mode.";
    textAt(@"Frame format", x, 207, 133);
    formatPicker = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [formatPicker addItemWithTitle:@"Raw (separate files)"];
#ifdef RF01_VDB
    [formatPicker addItemWithTitle:@"OpenVDB (one file)"];
#endif
    formatPicker.target = self;
    formatPicker.action = @selector(update:);
    formatPicker.toolTip =
        @"One VDB per capture. The estimate uses raw field sizes. Compressed size depends on the fields.";
    add(formatPicker, x + 145, 203, 208, 28);
    auto number = [&](NSString *label, int y) {
        textAt(label, x, y, 253);
        auto t = [NSTextField new];
        t.delegate = (id)self;
        t.alignment = NSTextAlignmentRight;
        add(t, x + 255, y - 2, 95, 24);
        return t;
    };
    start = number(@"Start at (simulation seconds)", 169);
    every = number(@"Capture every (s)", 135);
    period = number(@"Checkpoint every (s, 0 = off)", 101);
    textAt(@"Checkpoints include all fields needed to restart.", x, 72, 359).font =
        [NSFont systemFontOfSize:12];
    estimate = textAt(@"", x, 38, 360);
    estimate.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    textAt(@"Times are absolute, including after a restart.", x, 8, 355).textColor =
        NSColor.secondaryLabelColor;
    auto fresh = *config;
    fresh.restart = nil;
    fresh.resume = 0;
    [self applyState:fresh];

    alert.accessoryView = v;
    if (getenv("RF01_PANEL")) {
        if (getenv("RF01_PANEL_ONLY")) {
            disk.state = NSControlStateValueOn;
            if (getenv("BOMEX_PANEL")) {
                cases.selectedSegment=1;
                [self reset:nil];
            }
            if (getenv("RF01_PANEL_RESTART"))
                [self applyState:rfio::inspect(@(getenv("RF01_PANEL_RESTART")))];
            [self update:nil];
        }
        [alert.window layoutIfNeeded];
        NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
        [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
        [[rep representationUsingType:NSBitmapImageFileTypePNG
                           properties:@{}] writeToFile:@(getenv("RF01_PANEL")) atomically:YES];
        if (getenv("RF01_PANEL_ONLY"))
            exit(0);
    }
    while (getenv("RF01_TEST") || [alert runModal] == NSAlertFirstButtonReturn) {
        auto c = initial;
        c.minutes = sliders[0].intValue;
        if (!c.restart) {
            c.width = grid.selectedSegment ? 192 : 96;
            c.dt = sliders[1].floatValue;
            c.cfl = sliders[2].floatValue;
            c.amplitude = sliders[3].floatValue;
            c.sensible = sliders[4].floatValue;
            c.latent = sliders[5].floatValue;
            c.top = sliders[6].floatValue;
            c.inversion = inversion.state == NSControlStateValueOn;
        }
        c.disk = disk.state == NSControlStateValueOn;
        c.directory = config->directory;
        if (c.disk) {
            NSString *problem = nil;
            for (NSTextField *t in @[ start, every, period ]) {
                auto str = t.stringValue;
                if (!str.length || str.length > 5 ||
                    [str rangeOfCharacterFromSet:[NSCharacterSet
                                                     characterSetWithCharactersInString:@"0123456789"]
                                                     .invertedSet]
                            .location != NSNotFound ||
                    t.intValue > 86400)
                    problem = @"Enter whole seconds between 0 and 86400.";
            }
            c.first = start.intValue;
            c.interval = every.intValue;
            c.checkpoint = period.intValue;
            c.fields = 0;
            for (NSButton *b in fields)
                if (b.state == NSControlStateValueOn)
                    c.fields |= int(b.tag);
            c.sparse = formatPicker.indexOfSelectedItem == 1;
            if (c.first > c.end())
                problem = @"Recording starts after the run ends.";
            if (!c.interval)
                problem = @"Capture interval must be at least one second.";
            if (!c.fields && !c.checkpoint)
                problem = @"Choose a field or enable checkpoints.";
            if (c.first >= 0 && c.first <= c.end() && c.interval > 0 && c.interval <= 86400 &&
                !c.checkpoint && c.first + (c.end() - c.first) / c.interval * c.interval < c.resume)
                problem = @"No captures fall within the remaining run. Adjust the start or interval.";
            if (!destination)
                problem = @"Choose a folder for this recording.";
            if (problem) {
                NSAlert *error = [NSAlert new];
                error.messageText = problem;
                [error runModal];
                continue;
            }
            NSDateFormatter *format = [NSDateFormatter new];
            format.dateFormat = @"yyyyMMdd-HHmmss";
            NSString *name = [NSString stringWithFormat:@"%@-%@-%@", c.bomex ? @"BOMEX" : @"RF01", [format stringFromDate:[NSDate date]],
                                                        [NSUUID.UUID.UUIDString substringToIndex:6]];
            c.directory = [destination stringByAppendingPathComponent:name];
            NSDictionary *attrs = [NSFileManager.defaultManager attributesOfFileSystemForPath:destination
                                                                                        error:nil];
            double size = 0;
            for (int t = c.resume;; t = c.next(t)) {
                if (c.due(t, c.interval))
                    size += c.sparse ? 0 : __builtin_popcount(c.fields);
                if (c.saveState(t))
                    size += 6;
                if (t == c.end())
                    break;
            }
            size *= double(c.width) * c.width * 300 * 4;
            if (attrs && size > [attrs[NSFileSystemFreeSize] doubleValue]) {
                NSAlert *error = [NSAlert new];
                error.messageText = [NSString
                    stringWithFormat:
                        @"Fixed-size files need about %.2f GB. Choose a larger disk or reduce recording.",
                        size / 1e9];
                [error runModal];
                continue;
            }
        }
        *config = c;
        return YES;
    }
    return NO;
}
@end
