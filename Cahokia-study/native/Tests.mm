#include "Cloud.hpp"
#include "Sparse.hpp"
#import "SeedSettings.hpp"
#import <Foundation/Foundation.h>
#include <cmath>
#include <iostream>
#include <stdexcept>
using namespace cloud;
void require(bool ok) {
    if (!ok)
        throw std::runtime_error("Cahokia test failed");
}
static void settingsTests() {
    NSString *path = [NSTemporaryDirectory()
        stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".json"]];
    NSMutableArray<NSNumber *> *numbers = [NSMutableArray array];
    for (const auto &field : seedFields)
        [numbers addObject:@(atof(field.standard))];
    SeedSettings *standard = [SeedSettings seed:4294967295u numbers:numbers];
    require(standard.standard && !standard.noiseSeed);
    require(standard.shapeArguments.count == 9 && standard.mountainArguments.count == 6);
    // Every digit of an edited float must survive the file.
    numbers[Lift] = @.75;
    numbers[Roughness] = @.1234567;
    numbers[NoiseSeed] = @4294967295;
    SeedSettings *edited = [SeedSettings seed:7 numbers:numbers];
    require(edited && !edited.standard && [edited save:path error:nil]);
    require([[SeedSettings load:path] isEqual:edited]);
    require([edited.noiseSeed isEqual:@"4294967295"]);
    // Reject damaged files instead of substituting defaults.
    for (NSString *bad in @[ @"{}", @"[]", @"{\"version\":1,\"seed\":7}", @"broken" ]) {
        [bad writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        require(![SeedSettings load:path]);
    }
    [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    require(![SeedSettings load:path]);
    numbers[Generations] = @7;
    require(![SeedSettings seed:7 numbers:numbers]);
    numbers[Generations] = @3;
    numbers[MinRadius] = @3;
    require(![SeedSettings seed:7 numbers:numbers]);
}
int commandCoreTests(int argc, char **argv) {
    @autoreleasepool {
        settingsTests();
        Recipe r = readAssembly(CAHOKIA_DIR "/assembly.txt");
        require(r.parts.size() == 11 && r.parts[3].sx < 0);
        Recipe bad = r;
        bad.parts[0].rx = 0;
        bool rejected = false;
        try {
            validate(bad);
        } catch (...) {
            rejected = true;
        }
        require(rejected);
        Image highlights{1,1,{{.1f,.6f,1.f,1.f}}};
        auto original = highlights.rgb(), soft = highlights.rgb(0,1), dark = highlights.rgb(-2);
        require(original[1] == 255 && original[2] == 255 && soft[0] == original[0]);
        require(soft[1] < soft[2] && soft[2] < 255 && dark[0] < original[0]);
        require(highlights.rgb() == original);
        Image ramp{2,1,{{.02f,.18f,.36f,1.f},{.6f,1.f,2.f,1.f}}};
        auto ungraded = ramp.displayRgb(0,0);
        require(ungraded == ramp.rgb());
        auto previous = ungraded;
        for (float f : {.25f,.5f,.75f,1.f}) {
            auto graded = ramp.displayRgb(0,f);
            require(graded[0] == ungraded[0]);
            for (size_t i=1; i<graded.size(); ++i) require(graded[i] < previous[i]);
            previous = graded;
        }
        require(previous[3] < previous[4] && previous[4] < previous[5]);
        require(ramp.displayRgb(0,0) == ungraded);
        Renderer gpu;
        Grid g{32, 20, 16, .5};
        for (float d : {0.f, .15f}) {
            gpu.upload({g, std::vector<float>(g.count(), d)});
            Image img = gpu.draw({64});
            float expected = 1 - std::exp(-1.62f * d * g.nz * g.spacing);
            for (auto &color : img.pixels)
                require(std::abs(color[3] - expected) < .001);
        }
        // Exercise continuation PDFs, shadow visibility and path compaction
        // through the same renderer used by the interactive viewer.
        View v{48};
        v.samples = 16;
        Image pilot{}, baseline{};
        for (std::string mode : {"classic", "ratio", "short", "guide", "both", "spatial", "deep"}) {
            setenv("CAHOKIA_SAMPLING", mode.c_str(), 1);
            auto traced = gpu.trace(v, [&](unsigned n, const Image &img) {
                if (n != 8) return;
                if (mode == "classic") pilot = img;
                if (mode == "spatial" || mode == "deep") require(img.pixels == pilot.pixels);
            });
            if (mode == "classic") baseline = traced;
            if (mode == "spatial") require(traced.pixels != baseline.pixels);
            require(traced.pixels.size() == 48*30);
            for (const auto& px : traced.pixels)
                for (auto value : px) require(std::isfinite(value) && value >= 0);
        }
        unsetenv("CAHOKIA_SAMPLING");
        require(gpu.trace(v, [](unsigned, const Image &) {}).pixels == baseline.pixels);
        gpu.reset();
        require(!gpu.allocatedBytes());
        if (argc == 3 && std::string(argv[1]) == "--sparse") {
            // Run on a developed HERO_CLOUD so some paths reach the interior.
            SparseCache cache;
            GridInfo info;
            gpu.bindSparse(graphVolume(cache, argv[2], info, [] { return false; }));
            cache.current.reset();
            auto trace = [&] { return gpu.trace(v, [](unsigned, const Image &) {}); };
            const auto automatic = trace();
            setenv("CAHOKIA_SAMPLING", "diffusion", 1);
            require(automatic.pixels == trace().pixels);
            setenv("CAHOKIA_SAMPLING", "classic", 1);
            require(automatic.pixels != trace().pixels);
            unsetenv("CAHOKIA_SAMPLING");
            for (const auto &px : automatic.pixels)
                for (auto value : px)
                    require(std::isfinite(value) && value >= 0);
        } else if (argc > 1) {
            Assembly source(argv[1]);
            auto a = source.build(r, Grid::draft());
            auto b = source.build(r, Grid::draft());
            require(a.density == b.density && source.hits() > 0 &&
                    source.cachedBytes() <= Assembly::budget);
            r.parts[3].enabled = false;
            auto c = source.build(r, Grid::draft());
            require(c.density != a.density);
            // Give a large piece unique identities to fill the LRU beyond its
            // budget. Touch the newest entry and check the oldest was evicted.
            a = {};
            b = {};
            c = {};
            r.parts.resize(1);
            source.clearCache();
            r.parts[0].sx = r.parts[0].sy = r.parts[0].sz = 1.25;
            for (int i = 0; i < 8; i++) {
                r.parts[0].name = "cache-test-" + std::to_string(i);
                source.build(r, Grid::draft());
                std::cerr << "Residency " << (source.cachedBytes() >> 20) << " MiB\n";
                require(source.cachedBytes() <= Assembly::budget);
            }
            auto hits = source.hits();
            source.build(r, Grid::draft());
            require(source.hits() == hits + 1);
            r.parts[0].name = "cache-test-0";
            source.build(r, Grid::draft());
            require(source.hits() == hits + 1);
            source.clearCache();
            require(!source.cachedBytes());
            std::cout << "Cache hits " << source.hits() << "\n";
        }
        std::cout << "Cahokia checks passed\n";
    }
    return 0;
}
