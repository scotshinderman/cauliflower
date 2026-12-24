#pragma once
#import "HeroWindow.hpp"
#import "MovieRun.hpp"
#import "Network.hpp"
#import "NetworkCanvas.hpp"
#import "SeedRun.hpp"
@class NetworkTest;

// Shared by the window and its test driver only.
@interface NetworkWindow () {
  @package
    NSMutableArray<NSTextField *> *_fields, *_labels;
    NSButton *_apply, *_defaults, *_result;
    NSWindow *_window;
    NSView *_root;
    NetworkCanvas *_canvas;
    NSButton *_fit, *_expand, *_reload;
    NSTextField *_heading, *_legend, *_title, *_info, *_a, *_status;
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
    SeedRun *_cook;
    NSString *_activeRoot, *_lastRun;
    NSSegmentedControl *_basis;
    NSTextField *_seedField, *_job, *_seedTitle;
    NSButton *_generate;
    NSButton *_reset, *_animate;
    MovieRun *_movie;
    cloud::Animation _shot; // The movie being recorded.
    NSSegmentedControl *_output;
    NSArray *_stageRows;
    NSString *_stage;
    BOOL _quitting;

    NetworkTest *_test; // nil outside tests.
    NSImage *_particles[2];
    NSArray *_pointRows[2];

    NSArray *_rows;
    NSString *_run, *_previousRun;
    dispatch_queue_t _worker;
}
- (void)startSeed:(id)sender;
- (void)showResult:(id)sender;
- (void)record:(cloud::Animation)shot to:(NSURL *)movie;
- (void)basisChanged:(id)sender;
- (void)change:(id)sender;
- (void)inspector;
- (SeedSettings *)editedSettings;
- (NSString *)settingsPath;
@end
