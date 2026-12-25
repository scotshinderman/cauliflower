#include "Animate.hpp"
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
    // A movie joins the file without changing the cloud's own settings.
    const std::string file = path.fileSystemRepresentation;
    require(!loadShot(file));
    Animation shot{{}, -.3f, .6f, 30};
    shot.view.yaw = 1.f / 3;
    shot.view.panX = -1.234567e-5f;
    shot.view.zoom = 1.35f;
    shot.view.samples = 64;
    shot.view.sunColor = {.1f, .7f, 1.1f};
    saveShot(shot, file);
    require(sameShot(*loadShot(file), shot) && [[SeedSettings load:path] isEqual:edited]);
    shot.view.pitch = .2f;
    require(!sameShot(*loadShot(file), shot));
    saveShot(shot, file);
    require(sameShot(*loadShot(file), shot));
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    require([text containsString:@"\"roughness\" : 0.1234567,"] || [text containsString:@"\"roughness\" : 0.1234567\n"]);
    auto fails = [&](NSString *contents) {
        [contents writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        try {
            loadShot(file);
        } catch (const std::exception &) {
            return true;
        }
        return false;
    };
    require(fails(@"broken") && fails(@"{\"movie\":{\"seconds\":30}}"));
    require(fails([text stringByReplacingOccurrencesOfString:@"\"seconds\" : 30" withString:@"\"seconds\" : 90"]));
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
        Image wide{};
        for (std::string mode : {"classic", "ratio", "short", "guide", "both", "spatial", "deep", "wide"}) {
            setenv("CAHOKIA_SAMPLING", mode.c_str(), 1);
            auto traced = gpu.trace(v, [&](unsigned n, const Image &img) {
                if (n != 8) return;
                if (mode == "classic") pilot = img;
                if (mode == "spatial" || mode == "deep") require(img.pixels == pilot.pixels);
            });
            if (mode == "classic") baseline = traced;
            if (mode == "wide") wide = traced;
            if (mode == "spatial") require(traced.pixels != baseline.pixels);
            require(traced.pixels.size() == 48*30);
            for (const auto& px : traced.pixels)
                for (auto value : px) require(std::isfinite(value) && value >= 0);
        }
        unsetenv("CAHOKIA_SAMPLING");
        require(gpu.trace(v, [](unsigned, const Image &) {}).pixels == wide.pixels);
        // Thick enough for most light to bounce past the switch to wide bounces.
        gpu.upload({g, std::vector<float>(g.count(), 2)});
        auto brightness = [&](const char *mode) {
            setenv("CAHOKIA_SAMPLING", mode, 1);
            double sum = 0;
            for (auto &color : gpu.trace(v, [](unsigned, const Image &) {}).pixels)
                sum += color[0];
            unsetenv("CAHOKIA_SAMPLING");
            return sum;
        };
        const double exact = brightness("classic"), fast = brightness("wide");
        std::cout << "Wide bounces over classic brightness " << fast / exact << "\n";
        require(fast != exact && std::abs(fast / exact - 1) < .1);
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
            setenv("CAHOKIA_SAMPLING", "diffusion-wide", 1);
            require(automatic.pixels == trace().pixels);
            setenv("CAHOKIA_SAMPLING", "diffusion", 1);
            require(automatic.pixels != trace().pixels);
            setenv("CAHOKIA_SAMPLING", "classic", 1);
            require(automatic.pixels != trace().pixels);
            unsetenv("CAHOKIA_SAMPLING");
            for (const auto &px : automatic.pixels)
                for (auto value : px)
                    require(std::isfinite(value) && value >= 0);
        }
        std::cout << "Cahokia checks passed\n";
    }
    return 0;
}
