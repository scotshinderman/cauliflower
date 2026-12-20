#pragma once
#import <Cocoa/Cocoa.h>
#include "snapshot.hpp"
#include "live.hpp"
#include <algorithm>
#include <cmath>
#include <chrono>
#include <exception>

// RF_N describes the first saved recording. A live run may have either width.
// The comparison on the right is always the saved 192-grid simulation.
constexpr int N = RF_N;
using Fine = Frame<192>;
int exportPlots(int argc, char **argv);
static constexpr double savedY = 1697.5 / 3360.;
@interface Canvas : NSView
@property(nonatomic, strong) NSData *snapshotData;
@property BOOL anomaly, dragging, showGuide;
@property double guide;
@property int mode;
@property(nonatomic, strong) NSData *detail;
@property int index;
@property int liveWidth;
@property BOOL bomex, compact;
@property(nonatomic, copy) NSString *referenceDir;
- (int)maps:(NSRect *)r;
- (void)place:(NSPoint)p reset:(BOOL)reset;
@end
// Keep editable settings separate from the immutable values passed to a run.
@interface RunPanel : NSObject {
    NSSegmentedControl *grid;
    NSButton *inversion;
    NSMutableArray<NSSlider *> *sliders;
    NSMutableArray<NSTextField *> *values;
}
- (BOOL)edit:(RunConfig *)config;
@end
