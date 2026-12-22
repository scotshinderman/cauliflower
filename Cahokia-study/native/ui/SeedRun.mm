#import "SeedRun.hpp"
#import "CommandLine.hpp"
#include "SeedParameters.hpp"
#include <exception>
#include <string>
#include <vector>

@implementation SeedRun {
    NSString *_seed, *_work, *_reuse, *_mountain;
    cloud::SeedParameters _parsed;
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
// Serialized in shape-generate argument order, then mountain and its seed.
+ (NSArray<NSString *> *)parameters:(NSString *)key {
    auto parsed = key ? cloud::SeedParameters::parseKey(key.UTF8String) : std::nullopt;
    if (!parsed)
        parsed = cloud::SeedParameters::defaults();
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:cloud::SeedParameters::fieldCount];
    for (const auto &field : parsed->formattedFields())
        [out addObject:[NSString stringWithUTF8String:field.c_str()]];
    return out;
}
+ (NSString *)shapeFile:(NSString *)key {
    auto parsed = key ? cloud::SeedParameters::parseKey(key.UTF8String) : std::nullopt;
    if (!parsed)
        parsed = cloud::SeedParameters::defaults();
    return [NSString stringWithUTF8String:parsed->shapeFileName().c_str()];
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
    auto parsed = cloud::SeedParameters::parseKey(seed.UTF8String);
    if (!parsed) {
        self.finished(nil, @"Invalid seed parameters.");
        return;
    }
    _parsed = *parsed;
    _mountain = nil;
    _reuse = nil;
    // Only the first nine settings affect the sphere stream. Copy the final
    // generation so each published run remains independently reloadable.
    auto prevParsed = previous ? cloud::SeedParameters::parseKey(previous.UTF8String) : std::nullopt;
    if (prevParsed && _parsed.shapeEquals(*prevParsed)) {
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
    if (error && _log) {
        NSData *line = [[error stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
        [_log writeData:line];
    }
    [_log closeFile];
    _log = nil;
    NSString *seed = _seed;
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
    NSString *operation;
    NSArray *args;
    if (!_step) {
        operation = @"seed-noise";
        args = @[ @(_parsed.seed).stringValue, _work ];
    } else if (_step == 1) {
        operation = @"shape-generate";
        NSMutableArray *shapeArgs = [NSMutableArray arrayWithObject:chain];
        for (const auto &a : _parsed.shapeArgs())
            [shapeArgs addObject:[NSString stringWithUTF8String:a.c_str()]];
        args = shapeArgs;
    } else if (_step == 2) {
        operation = @"mountain";
        NSMutableArray *terrain = [NSMutableArray
            arrayWithObjects:@"native",
                             [(_mountain
                                   ?: _work) stringByAppendingPathComponent:@"Mountain/reference"],
                             points, [chain stringByAppendingPathComponent:@"mountain.points"],
                             nil];
        for (const auto &a : _parsed.mountainArgs())
            [terrain addObject:[NSString stringWithUTF8String:a.c_str()]];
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
    BOOL buildingBasis = _step == 2 && !_mountain && _parsed.noiseSeed >= 0;
    if (buildingBasis) {
        _mountain = [_work stringByAppendingPathComponent:@"terrain"];
        operation = @"seed-noise";
        args = @[ @(_parsed.noiseSeed).stringValue, _mountain ];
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
