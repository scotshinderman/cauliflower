// Movies of HERO_CLOUD evolved by the cloud solver. The solver (tower.mm) runs
// as a helper process and hands over one frame of density at a time.
#include "Animate.hpp"
#include "Bitmap.hpp"
#include "HeroVolume.hpp"
#include "LightingSettings.h"
#include "MetalCapture.hpp"
#include "MetalUtils.hpp"
#include "Movie.hpp"
#include "Sparse.hpp"
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <tbb/parallel_for.h>

namespace {
namespace fs = std::filesystem;
using namespace lighting;
using Half = _Float16;
constexpr size_t plane = size_t(cropX) * cropZ;

void save(const fs::path &path, const void *data, size_t bytes) {
    std::ofstream f(path, std::ios::binary);
    f.write(static_cast<const char *>(data), bytes);
    f.close();
    if (!f)
        throw std::runtime_error("Cannot write " + path.string());
}
// The simulator's axes are X, depth and height. Its depth runs against the
// viewer's Z, which keeps the cloud from being mirrored.
size_t address(int x, int y, int z) { return y * plane + size_t(cropZ - 1 - z) * cropX + x; }

void saveDetail(const std::vector<Half> &detail, const fs::path &folder) {
    save(folder / "detail.f16", detail.data(), detail.size() * sizeof(Half));
}
void saveForm(const std::vector<Half> &detail, const fs::path &folder) {
    // As restrictFog in HeroThermo.mm: whole 3x3x3 blocks fill 4 m cells.
    constexpr int N = 384, Z = 300, x0 = 48, y0 = 101, z0 = 45;
    std::vector<float> target(size_t(N) * N * Z);
    tbb::parallel_for(0, cropY / 3, [&](int k) {
        for (int j = 0; j < (cropZ + 2) / 3; j++)
            for (int i = 0; i < cropX / 3; i++) {
                float sum = 0;
                for (int c = 3 * k; c < 3 * k + 3; c++)
                    for (int b = 3 * j; b < std::min(3 * j + 3, cropZ); b++)
                        for (int a = 3 * i; a < 3 * i + 3; a++)
                            sum += float(detail[c * plane + size_t(b) * cropX + a]);
                target[(size_t(k + z0) * N + j + y0) * N + i + x0] = sum / 27;
            }
    });
    saveDetail(detail, folder);
    save(folder / "target.f32", target.data(), target.size() * sizeof(float));
}

// Removes its folder, which can hold several hundred megabytes.
struct Scratch {
    fs::path path;
    Scratch() {
        path = fs::path(NSTemporaryDirectory().fileSystemRepresentation) /
               [@"cahokia-" stringByAppendingString:NSUUID.UUID.UUIDString].UTF8String;
        fs::create_directories(path);
    }
    Scratch(const Scratch &) = delete;
    Scratch &operator=(const Scratch &) = delete;
    ~Scratch() {
        std::error_code ignored;
        fs::remove_all(path, ignored);
    }
};

// The solver's own process returns all its memory and can be stopped at once.
class Simulator {
    NSTask *task;
    fs::path log;

  public:
    Simulator(const fs::path &form, const fs::path &frames, int seconds) {
        log = frames.string() + ".log";
        NSBundle *app = NSBundle.mainBundle;
        NSURL *tool = [app URLForAuxiliaryExecutable:@"tower96"];
        if (!tool)
            throw std::runtime_error("The cloud simulator is missing from the app");
        [NSFileManager.defaultManager createFileAtPath:@(log.c_str()) contents:nil attributes:nil];
        task = [NSTask new];
        task.executableURL = tool;
        task.currentDirectoryURL = app.resourceURL; // Holds tower-all.metal.
        task.arguments = @[
            @(frames.c_str()), @(seconds).stringValue, @"every=1", @"bricks=1",
            [@"form=" stringByAppendingString:@((form / "target.f32").c_str())]
        ];
        task.standardError = [NSFileHandle fileHandleForWritingAtPath:@(log.c_str())];
        NSError *error = nil;
        if (![task launchAndReturnError:&error])
            throw std::runtime_error(error.localizedDescription.UTF8String);
    }
    Simulator(const Simulator &) = delete;
    Simulator &operator=(const Simulator &) = delete;
    ~Simulator() {
        if (task.running)
            [task terminate];
        [task waitUntilExit];
    }
    // False if cancelled first.
    bool wait(const fs::path &file, const std::function<bool()> &cancelled) {
        while (!fs::exists(file)) {
            if (cancelled())
                return false;
            // It may write its last frame between the two checks.
            if (!task.running && !fs::exists(file)) {
                std::ifstream in(log);
                std::string reason((std::istreambuf_iterator<char>(in)), {});
                throw std::runtime_error(reason.empty() ? "The cloud simulator stopped" : reason);
            }
            [NSThread sleepForTimeInterval:.02];
        }
        return true;
    }
};
} // namespace

namespace cloud {
static std::vector<Half> rearrange(const Volume &v) {
    if (v.grid.nx != cropX || v.grid.ny != cropY || v.grid.nz != cropZ)
        throw std::runtime_error("Animation needs the HERO_CLOUD frame");
    std::vector<Half> detail(plane * cropY);
    tbb::parallel_for(0, cropZ, [&](int z) {
        for (int y = 0; y < cropY; y++)
            for (int x = 0; x < cropX; x++)
                detail[address(x, y, z)] = Half(v.density[(size_t(z) * cropY + y) * cropX + x]);
    });
    return detail;
}
void writeDetail(const Volume &v, const std::string &folder) { saveDetail(rearrange(v), folder); }
void writeForm(const Volume &v, const std::string &folder) { saveForm(rearrange(v), folder); }
// Read the blocks back from the GPU. Their page table gives each one's place.
void writeForm(const SparseBinding &b, const std::string &folder) {
    std::vector<Half> detail(plane * cropY);
    auto &stage = capture::Scopes::instance().generation;
    const bool full = b.atlas.pixelFormat == MTLPixelFormatR32Float;
    const size_t width = full ? 4 : 2, row = atlasWidth * width, layer = row * atlasWidth;
    auto pages = metal::makeBuffer(stage.queue.device, @"Exported page table", b.pages.length,
                                   MTLResourceStorageModeShared);
    // One layer of blocks at a time.
    auto texels = metal::makeBuffer(stage.queue.device, @"Exported blocks", layer * tile,
                                    MTLResourceStorageModeShared);
    std::vector<simd_int3> origins(b.blocks, simd_int3{-1, -1, -1});
    for (unsigned first = 0; first < b.blocks; first += tilesPerLayer) {
        @autoreleasepool {
            capture::Region region(stage);
            auto cmd = [stage.queue commandBuffer];
            cmd.label = @"Export cloud";
            auto blit = [cmd blitCommandEncoder];
            if (!first)
                [blit copyFromBuffer:b.pages sourceOffset:0 toBuffer:pages destinationOffset:0
                                size:b.pages.length];
            [blit copyFromTexture:b.atlas
                             sourceSlice:0
                             sourceLevel:0
                            sourceOrigin:MTLOriginMake(0, 0, first / tilesPerLayer * tile)
                              sourceSize:MTLSizeMake(atlasWidth, atlasWidth, tile)
                                toBuffer:texels
                       destinationOffset:0
                  destinationBytesPerRow:row
                destinationBytesPerImage:layer];
            [blit endEncoding];
            [cmd commit];
            [cmd waitUntilCompleted];
            metal::check(cmd.status == MTLCommandBufferStatusCompleted, cmd.error);
        }
        if (!first)
            for (unsigned i = 0; i < pageCount; i++)
                if (int id = static_cast<const int *>(pages.contents)[i])
                    origins.at(id - 1) = simd_int3{int(i / (pagesY * pagesZ)), int(i / pagesZ % pagesY),
                                                   int(i % pagesZ)} * brick -
                                         simd_int3{biasX + startX, biasY + startY, biasZ + startZ};
        tbb::parallel_for(first, std::min(first + tilesPerLayer, b.blocks), [&](unsigned id) {
            unsigned n = id - first, u = n % tilesAcross * tile, v = n / tilesAcross * tile;
            for (int k = 0; k < brick; k++)
                for (int j = 0; j < brick; j++)
                    for (int i = 0; i < brick; i++) {
                        simd_int3 p = origins[id] + simd_int3{i, j, k};
                        if (p.x < 0 || p.y < 0 || p.z < 0 || p.x >= cropX || p.y >= cropY || p.z >= cropZ)
                            continue;
                        auto at = static_cast<const char *>(texels.contents) + k * layer +
                                  (v + j) * row + (u + i) * width;
                        detail[address(p.x, p.y, p.z)] = full ? Half(*reinterpret_cast<const float *>(at))
                                                              : *reinterpret_cast<const Half *>(at);
                    }
        });
    }
    saveForm(detail, folder);
}

bool animate(const std::string &form, const std::string &movie, const Animation &shot,
             const std::function<void(int, int)> &progress, const std::function<bool()> &cancelled) {
    if (shot.seconds < 1 || shot.seconds > Animation::longest)
        throw std::runtime_error("Animate 1 to 60 seconds");
    Scratch scratch;
    const fs::path frames = scratch.path / "frames";
    View view = shot.view;
    view.width = view.samples ? 960 : 1280;
    view.slice = -1;
    view.draft = false;
    view.cancelled = cancelled;
    Renderer gpu;
    Movie film([NSURL fileURLWithPath:@(movie.c_str())], view.width, view.width * 5 / 8, Animation::rate);
    Simulator simulator(form, frames, shot.seconds);
    const int total = shot.seconds + 1;
    for (int i = 0; i < total; i++) {
        @autoreleasepool {
            char name[16];
            std::snprintf(name, sizeof name, "%04d.bricks", i);
            if (!simulator.wait(frames / name, cancelled))
                return false;
            gpu.bindSparse(readBlocks((frames / name).string()));
            fs::remove(frames / name); // Lets the simulator continue.
            // New samples for each frame. A repeated pattern would look like a dirty lens.
            Image image = view.samples
                              ? gpu.trace(view, [](unsigned, const Image &) {}, i * view.samples)
                              : gpu.draw(view);
            if (image.pixels.empty() || cancelled())
                return false;
            auto rep = ui::bitmap(image.width, image.height,
                                  image.displayRgb(shot.exposure, shot.filmic));
            metal::check(rep != nil, nil, "Cannot create a movie frame");
            film.append(rep, cancelled);
            progress(i + 1, total);
        }
    }
    if (cancelled())
        return false;
    film.finish();
    return true;
}
} // namespace cloud

// Animate a saved cloud with the default camera and sun.
int commandAnimate(int argc, char **argv) {
    @autoreleasepool {
        try {
            if (argc < 3 || argc > 5)
                throw std::runtime_error("Cahokia animate RUN_FOLDER|HERO_CLOUD.vdb MOVIE.mp4 [seconds] [samples]");
            cloud::Animation shot{{}, 0, 0, argc > 3 ? std::stoi(argv[3]) : cloud::Animation::longest};
            shot.view.samples = argc > 4 ? std::stoi(argv[4]) : 0;
            Scratch form;
            @autoreleasepool {
                if (fs::path(argv[1]).extension() == ".vdb")
                    cloud::writeForm(cloud::heroVolume(argv[1]), form.path.string());
                else {
                    cloud::SparseCache cache;
                    cloud::GridInfo info;
                    auto path = fs::path(argv[1]) / "Billowy/hero/chain/HERO_CLOUD.vdb";
                    cloud::writeForm(cloud::graphVolume(cache, path.string(), info, [] { return false; }),
                                     form.path.string());
                }
            }
            auto start = [NSDate date];
            cloud::animate(form.path.string(), argv[2], shot,
                           [&](int done, int total) {
                               std::cout << done << "/" << total << "  " << -start.timeIntervalSinceNow
                                         << " s" << std::endl;
                           },
                           [] { return false; });
        } catch (const std::exception &e) {
            std::cerr << e.what() << std::endl;
            return 1;
        }
    }
    return 0;
}
