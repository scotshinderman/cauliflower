#import "NetworkTesting.hpp"

@implementation NetworkWindow (TestDriver)
- (void)save:(NSBitmapImageRep *)rep name:(NSString *)name {
    if (![[rep representationUsingType:NSBitmapImageFileTypePNG
                            properties:@{}] writeToFile:[_test stringByAppendingPathComponent:name]
                                             atomically:YES])
        exit(3);
}
- (void)capture:(NSString *)name {
    [_root layoutSubtreeIfNeeded];
    auto rep = [_root bitmapImageRepForCachingDisplayInRect:_root.bounds];
    [_root cacheDisplayInRect:_root.bounds toBitmapImageRep:rep];
    [self save:rep name:name];
}
// Exercise the same selection callback as a canvas click. A moved camera
// must return to the same image after changing both SOP and pane mode.
- (void)verifyPair:(NSBitmapImageRep *)rep right:(BOOL)right {
    if (right)
        _testRight = rep;
    else
        _testLeft = rep;
    if (!_testLeft || !_testRight)
        return;
    BOOL nodes = getenv("CAHOKIA_NODE_TEST") != nullptr;
    NSString *name = (nodes ? @[ @"front", @"orbit", @"shape", @"mountain" ]
                            : @[ @"front", @"orbit", @"reset", @"base" ])[_step];
    [self save:_testLeft name:[name stringByAppendingString:@"-native.png"]];
    [self save:_testRight
          name:[name stringByAppendingString:_traceLaunch ? @"-preview.png"
                                                          : _previousLaunch ? @"-previous.png"
                                                                            : @"-houdini.png"]];
    [self capture:[name stringByAppendingString:@"-viewer.png"]];
    _testLeft = _testRight = nil;
    if (_traceLaunch && getenv("CAHOKIA_TRACE_SEEDS")) {
        if (![SeedRun ready:_lastSeed] || ![[self runKey] isEqual:_lastSeed])
            exit(20);
        NSLog(@"Loaded %@", _lastSeed);
        if (_step++ == 0) {
            _seedField.stringValue = NSProcessInfo.processInfo.environment[@"CAHOKIA_TRACE_SEEDS"];
            if (![SeedRun ready:[self runKey]])
                exit(21);
            [_preview setTraceSamples:32];
            [self startSeed:nil];
            return;
        }
        exit(0);
    }
    if (nodes && _step) {
        if (_step == 3) {
            NSLog(@"Node regeneration passed");
            exit(0);
        }
        _savedFrame = _left.frame;
        _tabs.selectedSegment = 1;
        _canvas.choose(_step - 1);
        if (_step == 1) {
            _fields[8].stringValue = @"7";
            if ([self runKey])
                exit(18);
            [self inspector];
            _fields[8].stringValue = @"2";
            _fields[0].stringValue = @"12";
            _fields[1].stringValue = @"1.6";
        } else {
            _fields[10].stringValue = @"1.5";
            _fields[15].stringValue = @"76";
        }
        [self capture:_step == 1 ? @"shape-form.png" : @"mountain-form.png"];
        _step++;
        [_apply performClick:nil];
        return;
    }
    switch (_step++) {
    case 0:
        [_preview moveX:-.1 y:-.05 pan:NO];
        [_preview moveX:.04 y:.02 pan:YES];
        [_preview zoom:1.35];
        break;
    case 1:
        [_preview reset:nil];
        break;
    case 2:
        _canvas.choose(12);
        break;
    default:
        NSLog(@"Linked comparison passed");
        exit(0);
    }
}
- (void)verifyGeneration:(NSBitmapImageRep *)rep {
    NSString *seed = NSProcessInfo.processInfo.environment[@"CAHOKIA_GENERATE_TEST"];
    switch (_step++) {
    case 0:
        [self save:rep name:@"seed42.png"];
        [self capture:@"seed-ui.png"];
        _savedFrame = _left.frame;
        _seedField.stringValue = seed;
        [_generate performClick:nil];
        break;
    case 1:
        if (![_lastSeed isEqual:seed] || !NSEqualRects(_savedFrame, _left.frame))
            exit(13);
        [self save:rep name:@"generated.png"];
        [self capture:@"generated-ui.png"];
        _basis.selectedSegment = 1;
        [self basisChanged:nil];
        break;
    case 2:
        [self save:rep name:@"calibrated.png"];
        _basis.selectedSegment = 0;
        [self basisChanged:nil];
        break;
    default:
        [self save:rep name:@"cached.png"];
        NSLog(@"Generation checks passed");
        exit(0);
    }
}
- (void)verify:(NSBitmapImageRep *)rep {
    if (getenv("CAHOKIA_SPARSE_TEST")) {
        NSLog(@"Sparse graph test %d %@", _step, _stage);
        [self save:rep name:[NSString stringWithFormat:@"stage-%d.png", _step]];
        switch (_step++) {
        case 0:
            _savedFrame = _left.frame;
            [_preview moveX:-.12 y:.04 pan:NO];
            break;
        case 1:
            _canvas.choose(2);
            break;
        case 2:
            _canvas.choose(12);
            break;
        case 3:
            _canvas.choose(16);
            break;
        case 4:
            [_preview setTraceSamples:8];
            break;
        case 5:
            [_preview setTraceSamples:0];
            _tabs.selectedSegment = 1;
            _canvas.choose(1);
            _fields[11].stringValue = @"0.6";
            [self startSeed:nil];
            break;
        case 6:
            if (_cook.running || ![_lastSeed containsString:@",0.6,"])
                return;
            if (!NSEqualRects(_savedFrame, _left.frame))
                exit(31);
            exit(0);
        default:
            exit(32);
        }
        return;
    }
    if (_stageRows.count < 9 || _canvas.nodes.count != 28)
        exit(4);
    NSLog(@"Graph step %d %@", _step, _stage);
    switch (_step++) {
    case 0:
        [self save:rep name:@"front.png"];
        if (getenv("CAHOKIA_NATIVE_TEST"))
            exit([SeedRun ready:_lastSeed] ? 0 : 13);
        [self capture:@"network.png"];
        _savedFrame = _left.frame;
        [_preview moveX:-.16 y:-.07 pan:NO];
        [_preview moveX:.08 y:-.04 pan:YES];
        [_preview zoom:1.6];
        break;
    case 1:
        [self save:rep name:@"moved.png"];
        _tabs.selectedSegment = 2;
        _canvas.choose(4);
        _canvas.choose(12);
        if (_view.selectedSegment != 1 || !NSEqualRects(_savedFrame, _left.frame) ||
            _tabs.selectedSegment != 2)
            exit(5);
        break;
    case 2:
        [self save:rep name:@"wisps.png"];
        _view.selectedSegment = 0;
        [self change:_view];
        _savedFrame = _left.frame;
        _canvas.choose(16);
        if (_view.selectedSegment != 0 || !NSEqualRects(_savedFrame, _left.frame))
            exit(6);
        break;
    case 3:
        if (!_right.image || !_disneyRows.count)
            exit(7);
        [self save:rep name:@"returned.png"];
        [self capture:@"compare.png"];
        _tabs.selectedSegment = 0;
        _canvas.choose(0);
        if (!_rows.count || !_left.image || _right.hidden)
            exit(8);
        [self capture:@"points.png"];
        _canvas.choose(2);
        [_preview reset:nil];
        break;
    case 4:
        [self save:rep name:@"procedural.png"];
        _style.selectedSegment = 1;
        [self change:_style];
        _canvas.choose(9);
        _output.selectedSegment = 1;
        [self change:_output];
        break;
    case 5:
        if (![_stage.lastPathComponent isEqual:@"body.vdb"])
            exit(9);
        [self save:rep name:@"body-slice.png"];
        _style.selectedSegment = 0;
        _canvas.choose(16);
        break;
    case 6:
        [self save:rep name:@"reset.png"];
        _style.selectedSegment = 1;
        _output.selectedSegment = 0;
        _nextNode = 2;
        [[fallthrough]];
    default:
        while (_nextNode < 28) {
            NSString *current = _stage;
            _canvas.choose(_nextNode++);
            if (_right.hidden || !NSEqualRects(_savedFrame, _left.frame))
                exit(10);
            if (_stage && ![_stage isEqual:current])
                return;
        }
        NSLog(@"Graph checks passed");
        exit(0);
    }
}
@end
