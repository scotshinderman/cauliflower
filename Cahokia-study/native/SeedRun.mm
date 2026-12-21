#import "SeedRun.hpp"

@implementation SeedRun {
    NSString *_seed, *_work, *_reuse, *_mountain;
    NSArray<NSString *> *_params;
    NSFileHandle *_log;
    NSTask *_task;
    NSUInteger _step;
    BOOL _cancelled;
}
+ (BOOL)sparse {
#ifdef CAHOKIA_GRAPH_SPARSE
    NSString *backend = NSProcessInfo.processInfo.environment[@"CAHOKIA_NODES"];
    return !backend.length || [backend isEqual:@"sparse"];
#else
    return NO;
#endif
}
+ (NSString *)study {
    NSString *test = NSProcessInfo.processInfo.environment[@"CAHOKIA_NETWORK_TEST"];
    if (test.length && getenv("CAHOKIA_NATIVE_TEST"))
        return [test stringByAppendingPathComponent:@"Billowy"];
    return [@"~/Downloads/Cahokia-study/Billowy" stringByExpandingTildeInPath];
}
+ (NSString *)rootForSeed:(NSString *)seed {
    NSString *legacy = [[self study] stringByAppendingPathComponent:
        [NSString stringWithFormat:@"native/%@/Billowy",seed]];
    // A previous VDB cook can supply the same points and tables directly.
    if (![self sparse] || [NSFileManager.defaultManager isReadableFileAtPath:
            [legacy stringByAppendingPathComponent:@"corrected-chain/chain/mountain.points"]])
        return legacy;
    return [[self study] stringByAppendingPathComponent:
        [NSString stringWithFormat:@"sparse/%@/Billowy",seed]];
}
// Serialized in shape_run argument order, then mountain_run and its seed.
+ (NSArray<NSString *> *)parameters:(NSString *)key {
    NSArray *parts = [key componentsSeparatedByString:@","];
    if (parts.count == 17)
        return [parts subarrayWithRange:NSMakeRange(1, 16)];
    return @[
        @"1", @"2", @"0.25", @"1", @"30", @"1", @"1", @"2", @"3", @"7", @"3", @"0.4", @"2.01234",
        @"8", @"0", @"-1"
    ];
}
+ (NSString *)shapeFile:(NSString *)key {
    return [NSString stringWithFormat:@"shape%@.points", [self parameters:key][8]];
}
+ (BOOL)ready:(NSString *)seed {
    NSString *root = [self rootForSeed:seed];
    NSString *stages = [root stringByAppendingPathComponent:@"corrected-chain/chain"];
    if ([self sparse]) {
        for (NSString *path in @[
            [stages stringByAppendingPathComponent:[self shapeFile:seed]],
            [stages stringByAppendingPathComponent:@"mountain.points"],
            [root stringByAppendingPathComponent:@"flow/basis.bin"],
            [root.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"Mountain/reference/basis.bin"]
        ]) if (![NSFileManager.defaultManager isReadableFileAtPath:path]) return NO;
        return YES;
    }
    for (NSString *name in @[
             [self shapeFile:seed], @"mountain.points", @"density.vdb", @"clip5.vdb",
             @"profile1.vdb"
         ]) {
        if (![NSFileManager.defaultManager
                 attributesOfItemAtPath:[stages stringByAppendingPathComponent:name]
                                  error:nil]
                 .fileSize)
            return NO;
    }
    for (NSString *node in @[
             @"billowy2", @"billowy3", @"profile3", @"cloudclip1", @"cloudclip2", @"body",
             @"vdbfrompolygons2", @"volumenoisefog1", @"cloudwispynoise1", @"volumewrangle2",
             @"vdbcombine4", @"HERO_CLOUD"
         ]) {
        NSString *folder = [@[ @"billowy2", @"billowy3", @"profile3" ] containsObject:node]
                               ? @"corrected-chain"
                               : @"hero";
        NSString *path =
            [root stringByAppendingPathComponent:[NSString stringWithFormat:@"%@/chain/%@.vdb",
                                                                            folder, node]];
        if (![NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileSize)
            return NO;
    }
    return YES;
}
+ (NSString *)defaultSeed {
    NSString *last = [NSUserDefaults.standardUserDefaults stringForKey:@"BillowySeed"];
    return last && [self ready:last] ? last : @"42";
}
- (BOOL)running {
    return _seed != nil;
}
- (void)start:(NSString *)seed previous:(NSString *)previous {
    if (_seed)
        return;
    if ([SeedRun ready:seed]) {
        self.finished(seed, nil);
        return;
    }
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *parent = [SeedRun rootForSeed:seed]
                           .stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
    NSError *err = nil;
    if ([fm fileExistsAtPath:[parent stringByAppendingPathComponent:seed]]) {
        self.finished(nil, @"Incomplete seed folder. Choose another seed.");
        return;
    }
    if (![fm createDirectoryAtPath:parent
            withIntermediateDirectories:YES
                             attributes:nil
                                  error:&err]) {
        self.finished(nil, err.localizedDescription);
        return;
    }
    // Publish a complete folder by rename. Cancel never touches existing runs.
    _work =
        [parent stringByAppendingPathComponent:[@".building-"
                                                   stringByAppendingString:NSUUID.UUID.UUIDString]];
    _params = [SeedRun parameters:seed];
    _mountain = nil;
    _reuse = nil;
    // Only the first nine settings affect the sphere stream. Copy the final
    // generation so each published run remains independently reloadable.
    NSRange shape = NSMakeRange(0, 9);
    if (previous && [[_params subarrayWithRange:shape]
                        isEqual:[[SeedRun parameters:previous] subarrayWithRange:shape]]) {
        NSString *old = [[SeedRun rootForSeed:previous]
            stringByAppendingPathComponent:@"corrected-chain/chain"];
        NSString *path = [old stringByAppendingPathComponent:[SeedRun shapeFile:previous]];
        if ([fm isReadableFileAtPath:path])
            _reuse = path;
    }
    _seed = seed;
    _step = 0;
    _cancelled = NO;
    [self next];
}
- (void)finish:(NSString *)error {
    [_log closeFile];
    _log = nil;
    NSString *seed = _seed;
    _task = nil;
    _seed = nil;
    if (error && _work)
        [NSFileManager.defaultManager removeItemAtPath:_work error:nil];
    _work = nil;
    self.finished(error ? nil : seed, error);
}
- (void)cancel {
    if (!_seed)
        return;
    _cancelled = YES;
    if (_task.running)
        [_task terminate];
}
- (void)next {
    NSString *root = [_work stringByAppendingPathComponent:@"Billowy"];
    NSString *chain = [root stringByAppendingPathComponent:@"corrected-chain/chain"];
    NSString *hero = [root stringByAppendingPathComponent:@"hero/chain"];
    auto fm = NSFileManager.defaultManager;
    NSError *error = nil;
    if (_step == 1) {
        if (![fm createDirectoryAtPath:chain
                withIntermediateDirectories:YES
                                 attributes:nil
                                      error:&error]) {
            [self finish:error.localizedDescription];
            return;
        }
        NSString *path = [_work stringByAppendingPathComponent:@"progress.log"];
        [fm createFileAtPath:path contents:nil attributes:nil];
        _log = [NSFileHandle fileHandleForWritingAtPath:path];
    }
    NSString *points = [chain stringByAppendingPathComponent:[SeedRun shapeFile:_seed]];
    if (_step == 1 && _reuse) {
        if (![fm copyItemAtPath:_reuse toPath:points error:&error]) {
            [self finish:error.localizedDescription];
            return;
        }
        _step = 2;
    }
    NSArray *labels = @[
        @"Noise tables", @"Cloud shape", @"Mountain + fog", @"Clip base", @"First profile",
        @"Large lobes", @"Fine detail", @"Density profile", @"Base and body", @"Wisps", @"Composite"
    ];
    if (SeedRun.sparse) labels = @[@"Noise tables", @"Cloud shape", @"Mountain points"];
    if (_step == labels.count) {
        NSString *dest = [SeedRun rootForSeed:_seed].stringByDeletingLastPathComponent;
        if (![fm moveItemAtPath:_work toPath:dest error:&error]) {
            [self finish:error.localizedDescription];
            return;
        }
        [self finish:nil];
        return;
    }
    NSString *exe;
    NSArray *args;
    if (!_step) {
        exe = @"seed_noise";
        args = @[ [_seed componentsSeparatedByString:@","].firstObject, _work ];
    } else if (_step == 1) {
        exe = @"shape_run";
        args = [@[ chain ]
            arrayByAddingObjectsFromArray:[_params subarrayWithRange:NSMakeRange(0, 9)]];
    } else if (_step == 2) {
        exe = @"mountain_run";
        NSMutableArray *terrain = [NSMutableArray
            arrayWithObjects:@"native",
                             [(_mountain
                                   ?: _work) stringByAppendingPathComponent:@"Mountain/reference"],
                             points, [chain stringByAppendingPathComponent:@"mountain.points"],
                             nil];
        [terrain addObjectsFromArray:[_params subarrayWithRange:NSMakeRange(9, 6)]];
        if (!SeedRun.sparse) [terrain addObject:[chain stringByAppendingPathComponent:@"density.vdb"]];
        args = terrain;
    } else if (_step <= 7) {
        NSArray *stages =
            @[ @"density", @"clip5", @"profile1", @"billowy2", @"billowy3", @"profile3" ];
        NSUInteger i = _step - 2;
        exe = @"billowy_run";
        args = @[
            stages[i],
            [chain stringByAppendingPathComponent:[stages[i - 1]
                                                      stringByAppendingPathExtension:@"vdb"]],
            [chain
                stringByAppendingPathComponent:[stages[i] stringByAppendingPathExtension:@"vdb"]]
        ];
    } else {
        exe = @"billowy_hero";
        args = @[ @[ @"clips", @"wisps", @"finish" ][_step - 8], root, hero ];
    }
    // An optional second basis belongs exclusively to Mountain. The
    // downstream stages always use the main seed's noise and flow tables.
    BOOL buildingBasis = _step == 2 && !_mountain && _params[15].longLongValue >= 0;
    if (buildingBasis) {
        _mountain = [_work stringByAppendingPathComponent:@"terrain"];
        exe = @"seed_noise";
        args = @[ _params[15], _mountain ];
    }
    _task = [NSTask new];
    _task.executableURL = [NSBundle.mainBundle URLForAuxiliaryExecutable:exe];
    if (!_task.executableURL) {
        [self finish:[@"Missing helper " stringByAppendingString:exe]];
        return;
    }
    _task.arguments = args;
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    env[@"CAHOKIA_XNOISE_BASIS"] =
        [_work stringByAppendingPathComponent:@"Mountain/reference/basis.bin"];
    env[@"CAHOKIA_FLOW_BASIS"] = [root stringByAppendingPathComponent:@"flow/basis.bin"];
    _task.environment = env;
    if (_log) {
        _task.standardOutput = _log;
        _task.standardError = _log;
    }
    NSString *label = labels[_step];
    self.progress([NSString stringWithFormat:@"%lu/%lu  %@", (unsigned long)_step + 1,
                                             (unsigned long)labels.count, label]);
    __weak SeedRun *weak = self;
    _task.terminationHandler = ^(NSTask *completed) {
      dispatch_async(dispatch_get_main_queue(), ^{
        SeedRun *self = weak;
        if (!self)
            return;
        if (self->_cancelled) {
            [self finish:@"Cancelled"];
            return;
        }
        if (completed.terminationStatus) {
            [self finish:[NSString stringWithFormat:@"%@ failed (%d)", label,
                                                    completed.terminationStatus]];
            return;
        }
        if (!buildingBasis)
            self->_step++;
        [self next];
      });
    };
    if (![_task launchAndReturnError:&error])
        [self finish:error.localizedDescription];
}
@end
