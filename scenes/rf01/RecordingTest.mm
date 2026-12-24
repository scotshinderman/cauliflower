#include "RecordingTest.hpp"
#include "Checkpoint.hpp"
#include "DensityIO.hpp"
#include "DensityVDB.hpp"
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <stdexcept>
#include <vector>

void testRecording(NSString *root) {
    auto require = [](bool ok) {
        if (!ok)
            throw std::runtime_error("Recording test failed");
    };
    RunConfig c;
    c.width = getenv("RF01_TEST_FINE") ? 192 : 96;
    c.bomex = getenv("BOMEX_TEST") != nullptr;
    c.inversion = !c.bomex;
    c.amplitude = .075f;
    c.sensible = 13;
    c.dt = 3.25f;
    c.minutes = 1;
    c.first = 13;
    c.interval = 20;
    c.checkpoint = 30;
    c.fields = Liquid | Velocity | Qt | Ql | ThetaL;
    c.disk = true;
    c.directory = [root stringByAppendingPathComponent:@"whole"];
    std::atomic<bool> stop{false};
    std::vector<int> times;
    NSData *finalFrame = nil;
    auto sink = [&](NSData *plot, int t, id volume) {
        if (volume) {
            require([volume isKindOfClass:NSString.class]);
            times.push_back(t);
        }
        if (plot && t == 60)
            finalFrame = plot;
        return true;
    };
    live(c, sink, [](float) {}, &stop);
    auto fm = NSFileManager.defaultManager;
    require(times == std::vector<int>({13, 33, 53}) && finalFrame);
    NSData *original = finalFrame;
    finalFrame = nil;
    times.clear();

    auto checkpoint = [c.directory stringByAppendingPathComponent:@"43.rf01"];
    auto restart = rfio::inspect(checkpoint);
    require(restart.bomex == c.bomex);
    restart.disk = true;
    restart.sparse = false;
    restart.directory = [root stringByAppendingPathComponent:@"resumed"];
    live(restart, sink, [](float) {}, &stop);
    require(times == std::vector<int>({53}) && [original isEqualToData:finalFrame]);
    NSString *first = [c.directory stringByAppendingPathComponent:c.sparse ? @"rf.0002.vdb" : @"53.lwc"];
    NSString *second = [restart.directory stringByAppendingPathComponent:@"53.lwc"];
    require([readDensity(first) isEqualToData:readDensity(second)]);
    require([fm contentsEqualAtPath:[c.directory stringByAppendingPathComponent:@"60.rf01"]
                            andPath:[restart.directory stringByAppendingPathComponent:@"60.rf01"]]);
    NSArray *names = @[ @"u", @"v", @"w", @"theta_l", @"qt", @"ql" ];
    for (int i = 0; i < 6; i++)
        @autoreleasepool {
            NSString *name = [@"53" stringByAppendingPathExtension:names[i]];
            NSString *raw = [restart.directory stringByAppendingPathComponent:name];
#ifdef RF01_VDB
            if (c.sparse) {
                auto values = i < 3 ? density::readVelocity(first.fileSystemRepresentation, i)
                                    : density::read(first.fileSystemRepresentation, [names[i] UTF8String]);
                auto bytes = [NSData dataWithContentsOfFile:raw];
                require(bytes.length == values.size() * 4 &&
                        !memcmp(bytes.bytes, values.data(), bytes.length));
                continue;
            }
#endif
            require([fm contentsEqualAtPath:[c.directory stringByAppendingPathComponent:name] andPath:raw]);
        }
#ifdef RF01_VDB
    for (int i = 0; i < 3; i++) {
        auto path =
            [c.directory stringByAppendingPathComponent:[NSString stringWithFormat:@"rf.%04d.vdb", i]];
        auto info = density::inspect(path.fileSystemRepresentation);
        require(info.bomex == c.bomex && info.index == i && info.seconds == 13 + 20 * i && info.liquid && info.width == c.width);
    }
    printf("All five grids match raw output. Frame size %llu bytes.\n",
           [fm attributesOfItemAtPath:first error:nil].fileSize);
    restart.directory = [root stringByAppendingPathComponent:@"velocity"];
    restart.sparse = true;
    restart.fields = Velocity;
    restart.checkpoint = 0;
    times.clear();
    live(restart, sink, [](float) {}, &stop);
    auto only = [restart.directory stringByAppendingPathComponent:@"rf.0000.vdb"];
    auto info = density::inspect(only.fileSystemRepresentation);
    require(times.empty() && !info.liquid && info.seconds == 53 && info.index == 0);
#endif
    // A damaged state must fail before any output is created.
    auto bad = [root stringByAppendingPathComponent:@"damaged.rf01"];
    require([fm copyItemAtPath:checkpoint toPath:bad error:nil]);
    {
        std::fstream file(bad.fileSystemRepresentation, std::ios::binary | std::ios::in | std::ios::out);
        file.seekg(200);
        int byte = file.get();
        require(byte != EOF);
        file.seekp(200);
        file.put(char(byte ^ 1));
    }
    restart.restart = bad;
    restart.directory = [root stringByAppendingPathComponent:@"invalid"];
    bool rejected = false;
    try {
        live(restart, sink, [](float) {}, &stop);
    } catch (const std::exception &e) {
        rejected = strstr(e.what(), "checksum") != nullptr;
    }
    require(rejected && ![fm fileExistsAtPath:restart.directory]);
    printf("Damaged checkpoint rejected.\n");
    printf("Grid %d: timed capture, selection and restart at 43 s passed. Final state identical.\n", c.width);
}
