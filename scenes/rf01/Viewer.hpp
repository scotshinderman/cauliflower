#pragma once
#import <Cocoa/Cocoa.h>
#include "snapshot.hpp"
#include "live.hpp"
#include <algorithm>
#include <cmath>
#include <chrono>
#include <exception>

// The comparison on the right is always a saved 192-grid simulation. The first
// recording and a live run may have either width.
using Fine = Frame<192>;
// Grid width of a saved recording, or 0 if the size fits neither.
inline int recordedWidth(NSData *data) {
    return !data.length ? 0 : data.length % sizeof(Frame<96>) == 0 ? 96 : data.length % sizeof(Fine) == 0 ? 192 : 0;
}
inline NSUInteger frameBytes(int width) { return width == 96 ? sizeof(Frame<96>) : sizeof(Fine); }
static constexpr double savedY = 1697.5 / 3360.;
@interface Canvas : NSView
@property(nonatomic, strong) NSData *snapshotData;
@property BOOL anomaly, dragging, showGuide;
@property double guide;
@property int mode;
@property(nonatomic, strong) NSData *detail;
@property int index;
@property int liveWidth;
@property int savedWidth; // Grid of the first recording.
@property BOOL bomex, compact;
@property(nonatomic, copy) NSString *referenceDir, *deckDir;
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
