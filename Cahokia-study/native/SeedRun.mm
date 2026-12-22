#import "SeedRun.hpp"
#import "CommandLine.hpp"
#include <exception>
#include <string>
#include <vector>

static NSArray<NSString *> *const backends = @[ @"native", @"sparse" ];

@implementation SeedRun {
    NSString *_run, *_work, *_reuse, *_mountain;
    SeedSettings *_settings;
    NSFileHandle *_log;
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
+ (NSString *)folder:(NSString *)run backend:(NSString *)backend {
    return [[[self study] stringByAppendingPathComponent:backend] stringByAppendingPathComponent:run];
}
+ (NSString *)rootForRun:(NSString *)run {
    NSString *native = [[self folder:run backend:@"native"] stringByAppendingPathComponent:@"Billowy"];
    // A previous VDB cook can supply the same points and tables directly.
    if (![self sparse] || [NSFileManager.defaultManager isReadableFileAtPath:
            [native stringByAppendingPathComponent:@"corrected-chain/chain/mountain.points"]])
        return native;
    return [[self folder:run backend:@"sparse"] stringByAppendingPathComponent:@"Billowy"];
}
+ (SeedSettings *)settings:(NSString *)run {
    // IDs come from the command line and preferences. Never let one leave the cache.
    NSRange form = [run rangeOfString:@"^[0-9]{1,10}(-[A-Za-z0-9]+)?$"
                              options:NSRegularExpressionSearch];
    if (!run.length || form.location == NSNotFound)
        return nil;
    NSString *number = [run componentsSeparatedByString:@"-"].firstObject;
    if (number.longLongValue > UINT32_MAX)
        return nil;
    auto seed = uint32_t(number.longLongValue);
    for (NSString *backend in backends) {
        NSString *path =
            [[self folder:run backend:backend] stringByAppendingPathComponent:@"settings.json"];
        if (![NSFileManager.defaultManager fileExistsAtPath:path])
            continue;
        SeedSettings *saved = [SeedSettings load:path];
        return saved.seed == seed ? saved : nil;
    }
    return [run isEqual:number] ? [SeedSettings standard:seed] : nil;
}
+ (BOOL)exists:(NSString *)run {
    for (NSString *backend in backends)
        if ([NSFileManager.defaultManager fileExistsAtPath:[self folder:run backend:backend]])
            return YES;
    return NO;
}
+ (NSString *)runFor:(SeedSettings *)settings {
    NSString *seed = @(settings.seed).stringValue;
    if (settings.standard && [[self settings:seed] isEqual:settings])
        return seed;
    // Named variants such as 999-shoulder match by settings too.
    NSMutableSet<NSString *> *saved = [NSMutableSet set];
    for (NSString *backend in backends) {
        NSString *folder = [[self study] stringByAppendingPathComponent:backend];
        [saved addObjectsFromArray:[NSFileManager.defaultManager contentsOfDirectoryAtPath:folder
                                                                                    error:nil] ?: @[]];
    }
    for (NSString *run in [saved.allObjects
             sortedArrayUsingSelector:@selector(localizedStandardCompare:)])
        if (([run isEqual:seed] || [run hasPrefix:[seed stringByAppendingString:@"-"]]) &&
            [[self settings:run] isEqual:settings])
            return run;
    for (NSUInteger n = 1;; ++n) {
        NSString *run = [NSString stringWithFormat:@"%@-%lu", seed, (unsigned long)n];
        if (![self exists:run])
            return run;
    }
}
+ (BOOL)ready:(NSString *)run {
    SeedSettings *settings = [self settings:run];
    if (!settings)
        return NO;
    NSString *root = [self rootForRun:run];
    NSString *stages = [root stringByAppendingPathComponent:@"corrected-chain/chain"];
    if ([self sparse]) {
        for (NSString *path in @[
            [stages stringByAppendingPathComponent:settings.shapeFile],
            [stages stringByAppendingPathComponent:@"mountain.points"],
            [root stringByAppendingPathComponent:@"flow/basis.bin"],
            [root.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"Mountain/reference/basis.bin"]
        ]) if (![NSFileManager.defaultManager isReadableFileAtPath:path]) return NO;
        return YES;
    }
    for (NSString *name in @[
             settings.shapeFile, @"mountain.points", @"density.vdb", @"clip5.vdb",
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
+ (NSString *)defaultRun {
    NSString *last = [NSUserDefaults.standardUserDefaults stringForKey:@"BillowySeed"];
    return last && [self ready:last] ? last : @"42";
}
- (BOOL)running {
    return _run != nil;
}
- (void)start:(SeedSettings *)settings previous:(NSString *)previous {
    if (_run)
        return;
    NSString *run = [SeedRun runFor:settings];
    if ([SeedRun ready:run]) {
        self.finished(run, nil);
        return;
    }
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *folder = [SeedRun rootForRun:run].stringByDeletingLastPathComponent;
    NSString *parent = folder.stringByDeletingLastPathComponent;
    NSError *err = nil;
    if ([fm fileExistsAtPath:folder]) {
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
    _settings = settings;
    _mountain = nil;
    _reuse = nil;
    // Only the shape settings affect the sphere stream. Copy the final
    // generation so each published run remains independently reloadable.
    SeedSettings *old = previous ? [SeedRun settings:previous] : nil;
    if ([old.shapeArguments isEqual:settings.shapeArguments]) {
        NSString *path = [[[SeedRun rootForRun:previous]
            stringByAppendingPathComponent:@"corrected-chain/chain"]
            stringByAppendingPathComponent:old.shapeFile];
        if ([fm isReadableFileAtPath:path])
            _reuse = path;
    }
    _run = run;
    _step = 0;
    _cancelled = NO;
    [self next];
}
- (void)finish:(NSString *)error {
    if (error && _log) {
        NSData *line = [[error stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
        [_log writeData:line];
    }
    [_log closeFile];
    _log = nil;
    NSString *run = _run;
    _run = nil;
    if (error && _work)
        [NSFileManager.defaultManager removeItemAtPath:_work error:nil];
    _work = nil;
    self.finished(error ? nil : run, error);
}
- (void)cancel {
    if (!_run)
        return;
    _cancelled = YES;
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
        if (![_settings save:[_work stringByAppendingPathComponent:@"settings.json"] error:&error]) {
            [self finish:error.localizedDescription];
            return;
        }
        NSString *path = [_work stringByAppendingPathComponent:@"progress.log"];
        [fm createFileAtPath:path contents:nil attributes:nil];
        _log = [NSFileHandle fileHandleForWritingAtPath:path];
    }
    NSString *points = [chain stringByAppendingPathComponent:_settings.shapeFile];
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
        NSString *dest = [SeedRun rootForRun:_run].stringByDeletingLastPathComponent;
        if (![fm moveItemAtPath:_work toPath:dest error:&error]) {
            [self finish:error.localizedDescription];
            return;
        }
        [self finish:nil];
        return;
    }
    NSString *operation;
    NSArray *args;
    if (!_step) {
        operation = @"seed-noise";
        args = @[ @(_settings.seed).stringValue, _work ];
    } else if (_step == 1) {
        operation = @"shape-generate";
        args = [@[ chain ] arrayByAddingObjectsFromArray:_settings.shapeArguments];
    } else if (_step == 2) {
        operation = @"mountain";
        NSMutableArray *terrain = [NSMutableArray
            arrayWithObjects:@"native",
                             [(_mountain
                                   ?: _work) stringByAppendingPathComponent:@"Mountain/reference"],
                             points, [chain stringByAppendingPathComponent:@"mountain.points"],
                             nil];
        [terrain addObjectsFromArray:_settings.mountainArguments];
        if (!SeedRun.sparse) [terrain addObject:[chain stringByAppendingPathComponent:@"density.vdb"]];
        args = terrain;
    } else if (_step <= 7) {
        NSArray *stages =
            @[ @"density", @"clip5", @"profile1", @"billowy2", @"billowy3", @"profile3" ];
        NSUInteger i = _step - 2;
        operation = @"billowy";
        args = @[
            stages[i],
            [chain stringByAppendingPathComponent:[stages[i - 1]
                                                      stringByAppendingPathExtension:@"vdb"]],
            [chain
                stringByAppendingPathComponent:[stages[i] stringByAppendingPathExtension:@"vdb"]]
        ];
    } else {
        operation = @"hero";
        args = @[ @[ @"clips", @"wisps", @"finish" ][_step - 8], root, hero ];
    }
    // An optional second basis belongs exclusively to Mountain. The
    // downstream stages always use the main seed's noise and flow tables.
    BOOL buildingBasis = _step == 2 && !_mountain && _settings.noiseSeed;
    if (buildingBasis) {
        _mountain = [_work stringByAppendingPathComponent:@"terrain"];
        operation = @"seed-noise";
        args = @[ _settings.noiseSeed, _mountain ];
    }
    NSString *label = labels[_step];
    NSString *progress = [NSString stringWithFormat:@"%lu/%lu  %@", (unsigned long)_step + 1,
                                                           (unsigned long)labels.count, label];
    self.progress(progress);
    if (_log) {
        NSData *line = [[progress stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
        [_log writeData:line];
    }
    __weak SeedRun *weak = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            std::string commandName(operation.UTF8String);
            std::vector<std::string> storage;
            storage.reserve(args.count + 1);
            storage.emplace_back(commandName);
            for (NSString *argument in args)
                storage.emplace_back(argument.UTF8String ?: "");
            std::vector<char *> commandArgs;
            commandArgs.reserve(storage.size());
            for (auto &argument : storage)
                commandArgs.push_back(argument.data());
            int status = 0;
            NSString *failureMessage = nil;
            try {
                status = cahokiaRunCommand(commandName.c_str(), int(commandArgs.size()),
                                           commandArgs.data());
            } catch (const std::exception &exception) {
                status = 1;
                failureMessage = [NSString stringWithUTF8String:exception.what()];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                SeedRun *self = weak;
                if (!self)
                    return;
                if (self->_cancelled) {
                    [self finish:@"Cancelled"];
                    return;
                }
                if (status) {
                    NSString *reason = failureMessage
                        ?: [NSString stringWithFormat:@"failed (%d)", status];
                    [self finish:[NSString stringWithFormat:@"%@: %@", label, reason]];
                    return;
                }
                if (!buildingBasis)
                    self->_step++;
                [self next];
            });
        }
    });
}
@end
