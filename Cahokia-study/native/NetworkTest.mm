#import "NetworkTest.hpp"
#include "Bitmap.hpp"
#import "NetworkPrivate.hpp"
#import <AVFoundation/AVFoundation.h>
#include <cstdio>
#include <cstdlib>

namespace {
enum class Scenario {
    Graph,    // Every volume node, compare mode and slices. Needs native VDB stages.
    Native,   // Generate seed 42 and stop after the first image.
    Sparse,   // Sparse stages, path tracing and an edited run. Needs no assets.
    Generate, // A new seed, then the calibrated tables and back.
    Pair,     // Linked cameras in both panes.
    Nodes,    // Pair, then shape and Mountain edits.
    Seeds,    // Pair, then switch seeds while tracing.
};
NSString *environment(NSString *name) { return NSProcessInfo.processInfo.environment[name]; }
Scenario requested(bool paired, bool tracing) {
    if (paired) {
        if (tracing && environment(@"CAHOKIA_TRACE_SEEDS"))
            return Scenario::Seeds;
        return environment(@"CAHOKIA_NODE_TEST") ? Scenario::Nodes : Scenario::Pair;
    }
    if (environment(@"CAHOKIA_GENERATE_TEST"))
        return Scenario::Generate;
    if (environment(@"CAHOKIA_SPARSE_TEST"))
        return Scenario::Sparse;
    return environment(@"CAHOKIA_NATIVE_TEST") ? Scenario::Native : Scenario::Graph;
}
// The render queue may still be busy. Skip static destructors, which would
// release Metal objects under it and turn a clear result into a crash.
[[noreturn]] void quit(int status) {
    std::fflush(nullptr);
    std::_Exit(status);
}
NSData *pixels(NSBitmapImageRep *rep) {
    return [NSData dataWithBytes:rep.bitmapData length:rep.bytesPerRow * rep.pixelsHigh];
}
} // namespace

@implementation NetworkTest {
    // The window owns this object.
    __weak NetworkWindow *_owner;
    Scenario _scenario;
    NSString *_folder;
    int _step;
    NSInteger _nextNode;
    NSRect _frame;
    NSBitmapImageRep *_native, *_reference;
    NSData *_front, *_moved;
}
+ (instancetype)testForWindow:(NetworkWindow *)window {
    NSString *folder = environment(@"CAHOKIA_NETWORK_TEST");
    return folder.length ? [[self alloc] initWithWindow:window folder:folder] : nil;
}
- (instancetype)initWithWindow:(NetworkWindow *)window folder:(NSString *)folder {
    if (!(self = [super init]))
        return nil;
    _owner = window;
    _folder = [folder copy];
    _scenario = requested(window->_pairedLaunch, window->_traceLaunch);
    _step = 0;
    _nextNode = 2;
    _frame = NSZeroRect;
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:folder
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:&error])
        [self fail:error.localizedDescription];
    return self;
}

- (void)fail:(NSString *)reason {
    std::fprintf(stderr, "Network test failed after step %d: %s\n", _step, reason.UTF8String);
    quit(1);
}
- (void)pass:(NSString *)message {
    std::fprintf(stderr, "%s\n", message.UTF8String);
    quit(0);
}
- (void)require:(BOOL)condition otherwise:(NSString *)reason {
    if (!condition)
        [self fail:reason];
}
- (void)requireSameLayout {
    NetworkWindow *w = _owner;
    [self require:NSEqualRects(_frame, w->_left.frame)
        otherwise:@"The volume view moved or changed size"];
}
- (void)save:(NSBitmapImageRep *)rep name:(NSString *)name {
    if (!cloud::ui::writePNG(rep, [_folder stringByAppendingPathComponent:name]))
        [self fail:[@"Cannot write " stringByAppendingString:name]];
}
- (void)capture:(NSString *)name {
    NetworkWindow *w = _owner;
    NSView *root = w->_root;
    [root layoutSubtreeIfNeeded];
    auto rep = [root bitmapImageRepForCachingDisplayInRect:root.bounds];
    [root cacheDisplayInRect:root.bounds toBitmapImageRep:rep];
    [self save:rep name:name];
}

- (void)rendered:(NSBitmapImageRep *)rep {
    switch (_scenario) {
    case Scenario::Graph:
    case Scenario::Native:
        return [self graph:rep];
    case Scenario::Sparse:
        return [self sparse:rep];
    case Scenario::Generate:
        return [self generate:rep];
    case Scenario::Pair:
    case Scenario::Nodes:
    case Scenario::Seeds:
        _native = rep;
        return [self pair];
    }
}
- (void)renderedReference:(NSBitmapImageRep *)rep {
    if (_scenario != Scenario::Pair && _scenario != Scenario::Nodes && _scenario != Scenario::Seeds)
        return;
    _reference = rep;
    [self pair];
}
- (BOOL)cooked {
    NetworkWindow *w = _owner;
    if (_scenario == Scenario::Sparse && _step == 6) {
        [w showResult:nil];
        return YES;
    }
    if (_scenario == Scenario::Nodes) {
        [self requireSameLayout];
        [self require:w->_view.selectedSegment == 0 && w->_tabs.selectedSegment == 1
            otherwise:@"Regenerating left compare mode or the Parameters tab"];
        [self require:w->_canvas.selected == _step - 2
            otherwise:@"Regenerating changed the selected node"];
        [w showResult:nil];
        return YES;
    }
    return NO;
}

- (void)sparse:(NSBitmapImageRep *)rep {
    NetworkWindow *w = _owner;
    NSLog(@"Sparse graph test %d %@", _step, w->_stage);
    [self save:rep name:[NSString stringWithFormat:@"stage-%d.png", _step]];
    NSData *image = pixels(rep);
    switch (_step++) {
    case 0:
        _front = image;
        _frame = w->_left.frame;
        [w->_preview moveX:-.12 y:.04 pan:NO];
        break;
    case 1:
        [self require:![image isEqual:_front] otherwise:@"Orbiting did not change the image"];
        _moved = image;
        w->_canvas.choose(2);
        break;
    case 2:
        [self require:![image isEqual:_moved] otherwise:@"The particle fog matches HERO_CLOUD"];
        w->_canvas.choose(12);
        break;
    case 3:
        w->_canvas.choose(16);
        break;
    case 4:
        [self require:[image isEqual:_moved]
            otherwise:@"HERO_CLOUD changed after visiting other nodes"];
        [w->_preview setTraceSamples:8];
        break;
    case 5:
        [self require:![image isEqual:_moved] otherwise:@"Path tracing matches the preview"];
        [w->_preview setTraceSamples:0];
        w->_tabs.selectedSegment = 1;
        w->_canvas.choose(1);
        w->_fields[Roughness].stringValue = @"0.6";
        [w startSeed:nil];
        break;
    case 6: {
        SeedSettings *saved = [SeedRun settings:w->_lastRun];
        [self require:!w->_cook.running && [saved.values[Roughness] isEqual:@"0.6"]
            otherwise:@"The edited roughness was not saved with the run"];
        [self require:![w->_lastRun isEqual:@"42"]
            otherwise:@"The edited cloud reused the standard run"];
        [self require:![image isEqual:_moved] otherwise:@"The edited cloud matches the original"];
        [self requireSameLayout];
        // A short movie of the edited cloud, through the helper and the path tracer.
        auto shot = [w->_preview shot];
        shot.view.samples = 8;
        // Cancel a longer one first, once its first frame is done.
        auto report = w->_movie.progress;
        __weak NetworkWindow *window = w;
        w->_movie.progress = ^(NSString *label) {
          report(label);
          NetworkWindow *strong = window;
          if (strong && [label hasPrefix:@"Movie 1/6"])
              [strong->_animate performClick:nil];
        };
        shot.seconds = 5;
        [w record:shot to:[self movie:@"cancelled.mp4"]];
        [self require:w->_movie.running otherwise:@"The animation did not start"];
        break;
    }
    default:
        [self fail:@"Unexpected extra render"];
    }
}

- (NSURL *)movie:(NSString *)name {
    return [NSURL fileURLWithPath:[_folder stringByAppendingPathComponent:name]];
}
- (void)recorded:(NSURL *)movie error:(NSString *)error {
    NetworkWindow *w = _owner;
    if ([movie isEqual:[self movie:@"cancelled.mp4"]]) {
        [self require:[error isEqual:@"Cancelled"] && ![movie checkResourceIsReachableAndReturnError:nil]
            otherwise:@"Cancelling an animation did not stop it"];
        auto shot = [w->_preview shot];
        shot.seconds = 1;
        shot.view.samples = 8;
        shot.exposure = -.3f;
        shot.filmic = .6f;
        return [w record:shot to:[self movie:@"movie.mp4"]];
    }
    [self require:!error otherwise:[@"Animation: " stringByAppendingString:error ?: @""]];
    [self require:!w->_movie.running && w->_generate.enabled otherwise:@"The controls stayed locked"];
    auto saved = cloud::loadShot(w.settingsPath.fileSystemRepresentation);
    [self require:saved && cloud::sameShot(*saved, w->_shot) && saved->view.yaw && saved->filmic == .6f
        otherwise:@"The movie settings were not saved with the run"];
    [self require:[SeedRun settings:w->_lastRun].values[Roughness].doubleValue == .6
        otherwise:@"Saving the movie settings changed the cloud settings"];
    auto asset = [AVURLAsset URLAssetWithURL:movie options:nil];
    auto images = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
    [images generateCGImageAsynchronouslyForTime:kCMTimeZero
                               completionHandler:^(CGImageRef frame, CMTime, NSError *problem) {
                                 auto rep = frame ? [[NSBitmapImageRep alloc] initWithCGImage:frame] : nil;
                                 dispatch_async(dispatch_get_main_queue(), ^{
                                   [self checkMovie:rep error:problem];
                                 });
                               }];
}
- (void)checkMovie:(NSBitmapImageRep *)rep error:(NSError *)error {
    [self require:rep != nil otherwise:error.localizedDescription ?: @"The movie has no frames"];
    [self save:rep name:@"movie.png"];
    [self require:rep.pixelsWide == 960 && rep.pixelsHigh == 600 otherwise:@"Unexpected movie size"];
    [self capture:@"movie-ui.png"];
    [self pass:@"Sparse graph checks passed"];
}

- (void)graph:(NSBitmapImageRep *)rep {
    NetworkWindow *w = _owner;
    [self require:w->_stageRows.count >= 9 otherwise:@"Grid attributes are missing"];
    [self require:w->_canvas.nodes.count == 28 otherwise:@"Expected 28 nodes"];
    NSLog(@"Graph step %d %@", _step, w->_stage);
    switch (_step++) {
    case 0:
        [self save:rep name:@"front.png"];
        if (_scenario == Scenario::Native) {
            [self require:[SeedRun ready:w->_lastRun] otherwise:@"The generated run is incomplete"];
            [self pass:@"Native generation passed"];
        }
        [self capture:@"network.png"];
        _frame = w->_left.frame;
        [w->_preview moveX:-.16 y:-.07 pan:NO];
        [w->_preview moveX:.08 y:-.04 pan:YES];
        [w->_preview zoom:1.6];
        break;
    case 1:
        [self save:rep name:@"moved.png"];
        w->_tabs.selectedSegment = 2;
        w->_canvas.choose(4);
        w->_canvas.choose(12);
        [self requireSameLayout];
        [self require:w->_view.selectedSegment == 1 && w->_tabs.selectedSegment == 2
            otherwise:@"Selecting a node changed the view or inspector tab"];
        break;
    case 2:
        [self save:rep name:@"wisps.png"];
        w->_view.selectedSegment = 0;
        [w change:w->_view];
        _frame = w->_left.frame;
        w->_canvas.choose(16);
        [self requireSameLayout];
        [self require:w->_view.selectedSegment == 0 otherwise:@"Selecting a node left compare mode"];
        break;
    case 3:
        [self require:!w->_right.hidden otherwise:@"The reference pane is hidden"];
        [self save:rep name:@"returned.png"];
        [self capture:@"compare.png"];
        w->_tabs.selectedSegment = 0;
        w->_canvas.choose(0);
        [self require:w->_rows.count && w->_left.image && !w->_right.hidden
            otherwise:@"The point preview or its attributes are missing"];
        [self capture:@"points.png"];
        w->_canvas.choose(2);
        [w->_preview reset:nil];
        break;
    case 4:
        [self save:rep name:@"procedural.png"];
        w->_style.selectedSegment = 1;
        [w change:w->_style];
        w->_canvas.choose(9);
        w->_output.selectedSegment = 1;
        [w change:w->_output];
        break;
    case 5:
        [self require:[w->_stage.lastPathComponent isEqual:@"body.vdb"]
            otherwise:@"The Body port did not select body.vdb"];
        [self save:rep name:@"body-slice.png"];
        w->_style.selectedSegment = 0;
        w->_canvas.choose(16);
        break;
    case 6:
        [self save:rep name:@"reset.png"];
        w->_style.selectedSegment = 1;
        w->_output.selectedSegment = 0;
        _nextNode = 2;
        [[fallthrough]];
    default:
        // Nodes sharing a file do not render again, so keep selecting.
        while (_nextNode < 28) {
            NSString *current = w->_stage;
            w->_canvas.choose(_nextNode++);
            [self requireSameLayout];
            [self require:!w->_right.hidden otherwise:@"Selecting a node hid the reference"];
            if (w->_stage && ![w->_stage isEqual:current])
                return;
        }
        [self pass:@"Graph checks passed"];
    }
}

- (void)generate:(NSBitmapImageRep *)rep {
    NetworkWindow *w = _owner;
    NSString *seed = environment(@"CAHOKIA_GENERATE_TEST");
    switch (_step++) {
    case 0:
        [self save:rep name:@"seed42.png"];
        [self capture:@"seed-ui.png"];
        _frame = w->_left.frame;
        w->_seedField.stringValue = seed;
        [w->_generate performClick:nil];
        break;
    case 1:
        [self require:[w->_lastRun isEqual:seed] otherwise:@"The requested seed was not loaded"];
        [self requireSameLayout];
        [self save:rep name:@"generated.png"];
        [self capture:@"generated-ui.png"];
        w->_basis.selectedSegment = 1;
        [w basisChanged:nil];
        break;
    case 2:
        [self save:rep name:@"calibrated.png"];
        w->_basis.selectedSegment = 0;
        [w basisChanged:nil];
        break;
    default:
        [self save:rep name:@"cached.png"];
        [self pass:@"Generation checks passed"];
    }
}

// Wait for both panes. Input on either side drives the same camera.
- (void)pair {
    if (!_native || !_reference)
        return;
    NetworkWindow *w = _owner;
    NSArray *names = _scenario == Scenario::Nodes ? @[ @"front", @"orbit", @"shape", @"mountain" ]
                                                  : @[ @"front", @"orbit", @"reset", @"base" ];
    NSString *name = names[_step];
    NSString *kind = w->_traceLaunch      ? @"-preview.png"
                     : w->_previousLaunch ? @"-previous.png"
                                          : @"-houdini.png";
    [self save:_native name:[name stringByAppendingString:@"-native.png"]];
    [self save:_reference name:[name stringByAppendingString:kind]];
    [self capture:[name stringByAppendingString:@"-viewer.png"]];
    _native = _reference = nil;
    if (_scenario == Scenario::Seeds)
        return [self switchSeed];
    if (_scenario == Scenario::Nodes && _step)
        return [self editNode];
    switch (_step++) {
    case 0:
        [w->_preview moveX:-.1 y:-.05 pan:NO];
        [w->_preview moveX:.04 y:.02 pan:YES];
        [w->_preview zoom:1.35];
        break;
    case 1:
        [w->_preview reset:nil];
        break;
    case 2:
        w->_canvas.choose(12);
        break;
    default:
        [self pass:@"Linked comparison passed"];
    }
}
- (void)switchSeed {
    NetworkWindow *w = _owner;
    [self require:[SeedRun ready:w->_lastRun] otherwise:@"The displayed run is incomplete"];
    [self require:[[w editedSettings] isEqual:[SeedRun settings:w->_lastRun]]
        otherwise:@"The editor fields differ from the run's saved settings"];
    NSLog(@"Loaded %@", w->_lastRun);
    if (_step++)
        [self pass:@"Seed switching passed"];
    w->_seedField.stringValue = environment(@"CAHOKIA_TRACE_SEEDS");
    [self require:[SeedRun ready:[SeedRun runFor:[w editedSettings]]]
        otherwise:@"Generate the CAHOKIA_TRACE_SEEDS run first"];
    [w->_preview setTraceSamples:32];
    [w startSeed:nil];
}
- (void)editNode {
    NetworkWindow *w = _owner;
    if (_step == 3)
        [self pass:@"Node regeneration passed"];
    _frame = w->_left.frame;
    w->_tabs.selectedSegment = 1;
    w->_canvas.choose(_step - 1);
    if (_step == 1) {
        w->_fields[Generations].stringValue = @"7";
        [self require:![w editedSettings] otherwise:@"Seven generations should be rejected"];
        [w inspector];
        w->_fields[Generations].stringValue = @"2";
        w->_fields[ShapeSeed].stringValue = @"12";
        w->_fields[GuideLength].stringValue = @"1.6";
    } else {
        w->_fields[Amplitude].stringValue = @"1.5";
        w->_fields[NoiseSeed].stringValue = @"76";
    }
    [self capture:_step == 1 ? @"shape-form.png" : @"mountain-form.png"];
    _step++;
    [w->_apply performClick:nil];
}
@end
