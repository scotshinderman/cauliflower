#pragma once
#import "Network.hpp"
#import "NetworkCanvas.hpp"
#import "HeroWindow.hpp"
#import "SeedRun.hpp"

@interface NetworkWindow (TestDriver)
- (void)verify:(NSBitmapImageRep *)rep;
- (void)verifyPair:(NSBitmapImageRep *)rep right:(BOOL)right;
- (void)verifyGeneration:(NSBitmapImageRep *)rep;
- (void)save:(NSBitmapImageRep *)rep name:(NSString *)name;
@end

@interface NetworkWindow () {
    @protected
    NSMutableArray<NSTextField *> *_fields, *_labels;
    NSButton *_apply, *_defaults, *_result;
    NSWindow *_window;
    NSView *_root;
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
- (void)inspector;
- (void)showResult:(id)sender;
- (void)startSeed:(id)sender;
- (void)basisChanged:(id)sender;
- (void)change:(id)sender;
- (NSString *)runKey;
@end
