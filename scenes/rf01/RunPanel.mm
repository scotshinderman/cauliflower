#include "Viewer.hpp"
@implementation RunPanel
- (void)changed:(NSSlider *)s {
    int j = int(s.tag);
    double step[] = {1, .25, .01, .005, 1, 1, 1};
    s.doubleValue = round(s.doubleValue / step[j]) * step[j];
    values[j].stringValue = [NSString stringWithFormat:j == 3             ? @"%.3f"
                                                       : j == 1 || j == 2 ? @"%.2f"
                                                                          : @"%.0f",
                                                       s.doubleValue];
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
    c.width = N;
    [self fill:c];
}
- (BOOL)edit:(RunConfig *)config {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"New Metal simulation";
    alert.informativeText = @"Start at 00:00 in the left panel. The saved comparison and 3D movie stay "
                            @"unchanged. A new run replaces any unsaved live frames.";
    [alert addButtonWithTitle:@"Start run"];
    [alert addButtonWithTitle:@"Cancel"];
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 456, 360)];
    auto textAt = [&](NSString *s, int x, int y, int w) {
        auto t = [NSTextField labelWithString:s];
        t.frame = NSMakeRect(x, y, w, 20);
        [v addSubview:t];
        return t;
    };
    textAt(@"Horizontal grid", 0, 331, 148);
    grid = [NSSegmentedControl segmentedControlWithLabels:@[ @"96²   •   35 m", @"192²   •   17.5 m" ]
                                             trackingMode:NSSegmentSwitchTrackingSelectOne
                                                   target:nil
                                                   action:nil];
    grid.frame = NSMakeRect(163, 328, 290, 28);
    [v addSubview:grid];
    textAt(@"3.36 km square    •    300 levels at 5 m    •    WENO-9", 0, 302, 452).textColor =
        NSColor.secondaryLabelColor;
    sliders = [NSMutableArray array];
    values = [NSMutableArray array];
    NSArray *names = @[
        @"Duration (min)", @"Max timestep (s)", @"CFL target", @"Initial noise (±K)", @"Sensible heat (W/m²)",
        @"Latent heat (W/m²)", @"Cloud-top flux (W/m²)"
    ];
    double lo[] = {1, .25, .2, 0, 0, 0, 0}, hi[] = {120, 4, .65, .2, 60, 250, 130};
    for (int j = 0; j < 7; j++) {
        int y = 267 - j * 33;
        textAt(names[j], 0, y, 163);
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
    textAt(@"Frames every 30 simulated seconds. Stop keeps completed frames.", 0, 0, 456).font =
        [NSFont systemFontOfSize:12];
    [self fill:*config];
    alert.accessoryView = v;
    if (getenv("RF01_PANEL")) {
        [alert.window layoutIfNeeded];
        NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
        [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
        [[rep representationUsingType:NSBitmapImageFileTypePNG
                           properties:@{}] writeToFile:@(getenv("RF01_PANEL")) atomically:YES];
    }
    if (!getenv("RF01_TEST") && [alert runModal] != NSAlertFirstButtonReturn)
        return NO;
    *config = {
        grid.selectedSegment ? 192 : 96, sliders[0].intValue,   sliders[1].floatValue,
        sliders[2].floatValue,           sliders[3].floatValue, sliders[4].floatValue,
        sliders[5].floatValue,           sliders[6].floatValue, inversion.state == NSControlStateValueOn};
    return YES;
}
@end
