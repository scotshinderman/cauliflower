#include "Sparse.hpp"
// Headless Basic Billowy preview. Inputs are XYZR particles and the two
// seeded noise tables. Only page counts and finished RGBA images are read back.
#include "BillowyNoise.hpp"
#include "Bitmap.hpp"
#include "Cloud.hpp"
#include "Flow.hpp"
#include "LightingSettings.h"
#include "MetalCapture.hpp"
#include "MetalUtils.hpp"
#include "NodeComputeTypes.hpp"
#include "XNoise4.hpp"
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <chrono>
#include <cstring>
#include <filesystem>
#include <iostream>
#include <map>

namespace {
using Buf = id<MTLBuffer>;
using Clock = std::chrono::steady_clock;
using Path = std::filesystem::path;
using Params = nodecompute::BillowyParams;
using Surface = nodecompute::SurfaceParams;
using namespace lighting;
unsigned atlasDepth(unsigned blocks) {
    return std::max(1u, (blocks + tilesPerLayer - 1) / tilesPerLayer) * tile;
}
id<MTLLibrary> sparseLibrary(id<MTLDevice> gpu) {
    NSURL *url = [NSBundle.mainBundle URLForResource:@"sparse" withExtension:@"metallib"];
    NSError *error = nil;
    id<MTLLibrary> lib = url ? [gpu newLibraryWithURL:url error:&error] : nil;
    cloud::metal::check(lib != nil, error, "Cahokia sparse Metal library is unavailable");
    return lib;
}
constexpr unsigned leafVoxelCount = nodecompute::leafVoxelCount;

struct CloudGPU {
    id<MTLDevice> gpu;
    id<MTLCommandQueue> queue;
    cloud::metal::PipelineCache kernels;
    id<MTLTexture> atlas;
    Buf origins, pages, basis, flow, body;
    // A single live recipe owns all compact stage atlases. Only construction
    // uses padded fields. The command line skips intermediate snapshots.
    const bool graph;
    std::map<std::string, cloud::SparseBinding> stages;
    unsigned n, low;
    size_t peak;
    Clock::time_point start;

    explicit CloudGPU(bool keepStages) : graph(keepStages) {
        n = low = 0;
        peak = 0;
        start = Clock::now();
        auto &scopes = cloud::capture::Scopes::instance();
        gpu = scopes.device;
        queue = scopes.generation.queue;
        kernels = cloud::metal::PipelineCache(sparseLibrary(gpu));
    }
    double elapsed() const { return std::chrono::duration<double>(Clock::now() - start).count(); }
    void mark(const char *name) {
        std::cerr << name << " " << elapsed() << " s, Metal bytes " << gpu.currentAllocatedSize
                  << "\n";
    }
    // Transfer ownership to the calling scope, avoiding an autoreleased
    // reference that would keep scratch volumes alive through rendering.
    Buf alloc(NSString *label, size_t bytes, const void *data = nullptr, bool shared = false)
        __attribute__((ns_returns_retained)) {
        Buf buf = cloud::metal::makeBuffer(gpu, label, bytes,
                                           (shared || data) ? MTLResourceStorageModeShared
                                                            : MTLResourceStorageModePrivate,
                                           data);
        peak = std::max<size_t>(peak, gpu.currentAllocatedSize);
        return buf;
    }
    id<MTLTexture> atlasTexture(NSString *label, unsigned blocks, MTLPixelFormat format)
        __attribute__((ns_returns_retained)) {
        return cloud::metal::makeTexture3D(
            gpu, label, MTLSizeMake(atlasWidth, atlasWidth, atlasDepth(blocks)), format,
            MTLStorageModePrivate);
    }
    Buf scalar(NSString *label) __attribute__((ns_returns_retained)) {
        return alloc(label, sizeof(float) * n);
    }
    cloud::metal::Pipeline kernel(NSString *name) {
        return [name isEqual:@"render"] ? kernels.preview(name, false, true) : kernels.get(name);
    }
    template <class F>
    void submit(const char *name, F encode, NSString *detail = nil,
                id<MTLCommandQueue> target = nil) {
        @autoreleasepool {
            auto cmd = [(target ?: queue) commandBuffer];
            cmd.label = detail ? [NSString stringWithFormat:@"%@ · %s", detail, name] : @(name);
            auto e = [cmd computeCommandEncoder];
            e.label = cmd.label;
            [e setComputePipelineState:kernel(@(name))];
            encode(e);
            cloud::metal::submit(cmd, e);
        }
    }
    template <class T>
    void run(const char *name, unsigned count, T args, std::initializer_list<Buf> buffers,
             int repeat = 1, NSString *detail = nil) {
        // macOS stops work that keeps the screen waiting, so submit only a few
        // iterations at once.
        constexpr int most = 2;
        for (int first = 0; first < repeat; first += most)
            submit(
                name,
                [&](id<MTLComputeCommandEncoder> e) {
                    [e setBytes:&args length:sizeof(args) atIndex:0];
                    int slot = 1;
                    for (Buf b : buffers)
                        [e setBuffer:b offset:0 atIndex:slot++];
                    for (int k = first; k < std::min(first + most, repeat); ++k) {
                        // Iterated stencil kernels alternate the last two bindings.
                        if (k) {
                            auto tail = buffers.end() - 2;
                            [e setBuffer:tail[k % 2] offset:0 atIndex:slot - 2];
                            [e setBuffer:tail[1 - k % 2] offset:0 atIndex:slot - 1];
                        }
                        [e dispatchThreads:MTLSizeMake(count, 1, 1)
                            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    }
                },
                detail);
    }
    void capture(const char *name, Buf src, unsigned length, unsigned mode = 0) {
        if (!graph)
            return;
        @autoreleasepool {
            NSString *node = @(name);
            auto label = [&](NSString *role) {
                return [NSString stringWithFormat:@"%@ · %@", node, role];
            };
            Buf visible = alloc(label(@"Page table"), pageCount * sizeof(int));
            auto cmd = [queue commandBuffer];
            cmd.label = label(@"Clear page table");
            auto blit = [cmd blitCommandEncoder];
            blit.label = cmd.label;
            [blit fillBuffer:visible range:NSMakeRange(0, visible.length) value:0];
            [blit endEncoding];
            [cmd commit];
            simd_uint2 cfg = {length, mode};
            run("visiblePages", n / 2, cfg, {pages, origins, src, visible}, 1, node);
            constexpr unsigned rowsN = pageRows;
            Buf rows = alloc(label(@"Row offsets"), rowsN * sizeof(unsigned));
            Buf counts = alloc(label(@"Brick counts"), sizeof(simd_uint2), nullptr, true);
            run("countRows", rowsN, 0, {visible, rows}, 1, node);
            run("scanRows", 1, rowsN, {rows, counts}, 1, node);
            unsigned blocks = static_cast<unsigned *>(counts.contents)[1];
            auto tex = atlasTexture(label(@"Volume atlas"), blocks,
                                    std::string_view(name) == "HERO_CLOUD" ? MTLPixelFormatR32Float
                                                                           : MTLPixelFormatR16Float);
            if (blocks) {
                Buf compact = alloc(label(@"Compact brick origins"), blocks * sizeof(simd_int4));
                run("compactPages", rowsN, 0, {visible, compact, rows}, 1, node);
                submit(
                    "snapshotAtlas",
                    [&](id<MTLComputeCommandEncoder> e) {
                        [e setBytes:&cfg length:sizeof cfg atIndex:0];
                        [e setBuffer:pages offset:0 atIndex:1];
                        [e setBuffer:compact offset:0 atIndex:2];
                        [e setBuffer:src offset:0 atIndex:3];
                        [e setTexture:tex atIndex:0];
                        [e dispatchThreads:MTLSizeMake(blocks * tileVolume, 1, 1)
                            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    },
                    node);
            }
            stages[name] = {kernels.library(), visible, tex, blocks};
        }
    }
    void raster(const Path &root) {
        billowy::XNoise4 noise((root / "Mountain/reference/basis.bin").c_str());
        billowy::Flow wind((root / "Billowy/flow/basis.bin").c_str());
        basis = alloc(@"Billowy noise basis", sizeof noise, &noise);
        flow = alloc(@"Flow noise basis", sizeof wind, &wind);
        std::ifstream in(root / "Billowy/corrected-chain/chain/mountain.points");
        std::vector<simd_float4> spheres;
        float x, y, z, r;
        while (in >> x >> y >> z >> r) {
            if (r < .075f)
                continue;
            spheres.push_back(simd_float4{x, y, z, r} * 20.f);
        }
        if (!in.eof() || spheres.empty())
            throw std::runtime_error("Expected XYZR spheres");
        unsigned total = unsigned(spheres.size());
        constexpr unsigned rowCount = pageRows;
        Buf points = alloc(@"Mountain spheres XYZR", total * sizeof(simd_float4), spheres.data());
        Buf count = alloc(@"Lower and total brick counts", sizeof(simd_uint2), nullptr, true);
        Buf rows = alloc(@"Construction row offsets", rowCount * sizeof(unsigned));
        pages = alloc(@"Construction page table", pageCount * sizeof(int));
        run("markPages", pageCount, total, {pages, points});
        run("countRows", rowCount, 0, {pages, rows});
        run("scanRows", 1, rowCount, {rows, count});
        auto sizes = static_cast<unsigned *>(count.contents);
        low = sizes[0] * leafVoxelCount;
        n = sizes[1] * leafVoxelCount;
        if (!low || n < low)
            throw std::runtime_error("Empty cloud base");
        std::cerr << n / leafVoxelCount << " blocks, " << low / leafVoxelCount << " lower blocks\n";
        origins = alloc(@"Construction brick origins", n / leafVoxelCount * sizeof(simd_int4));
        run("compactPages", rowCount, 0, {pages, origins, rows});
        body = scalar(@"Rasterized cloud density");
        run("rasterCloud", n / 2, total, {origins, points, body});
        capture("density", body, n);
        run("clipBase", low, 0, {origins, body});
        capture("clip5", body, n);
        mark("raster");
    }
    Buf distance(float iso, int step, int iterations) __attribute__((ns_returns_retained)) {
        Buf a = scalar(@"Signed distance A"), b = scalar(@"Signed distance B");
        Surface cfg{};
        cfg.iso = iso;
        cfg.step = step;
        run("initializeDistance", n, cfg, {pages, origins, body, a});
        run("relaxDistance", n, cfg, {pages, origins, a, b}, iterations);
        return iterations % 2 ? b : a;
    }
    void profile(unsigned last) {
        Buf sdf = distance(.1f, 1, last ? 32 : 16);
        run("adjustProfile", n, last, {body, sdf});
        capture(last ? "profile3" : "profile1", body, n);
        mark(last ? "profile3" : "profile1");
    }
    void billows(bool detail = false) {
        Buf history = nil;
        for (int pass = detail ? 4 : 0; pass <= (detail ? 4 : 3); ++pass)
            @autoreleasepool {
                bool fine = pass == 4;
                int k = fine ? 0 : pass;
                const billowy::BillowyPreset preset(fine, k);
                Params cfg{};
                cfg.preset = {preset.amplitude, preset.scale, preset.offset, preset.gamma};
                cfg.dx = .05f;
                cfg.fine = fine;
                cfg.reach = preset.reach;
                cfg.history.size.x = history != nil;
                cfg.history.size.y = k < 3 && !fine;
                Buf sdf = distance(.5f, fine ? 1 : 2, 24);
                NSString *label = [NSString stringWithFormat:@"Billow pass %d", pass + 1];
                Buf next = scalar([label stringByAppendingString:@" · density"]);
                Buf memory = cfg.history.size.y
                                 ? scalar([label stringByAppendingString:@" · history"])
                                 : nil;
                constexpr unsigned batch = 2048 * leafVoxelCount;
                for (unsigned i = 0; i < n; i += batch) {
                    cfg.firstLeaf = i / leafVoxelCount;
                    run("sparseBillow", std::min(batch, n - i), cfg,
                        {pages, origins, body, sdf, history ?: body, basis, flow, next,
                         memory ?: next},
                        1, [NSString stringWithFormat:@"%@ · brick %u", label, cfg.firstLeaf]);
                }
                body = next;
                history = memory;
                if (pass >= 3)
                    capture(fine ? "billowy3" : "billowy2", body, n);
                mark("billow");
            }
    }
    void wisps() {
        Buf planes = alloc(@"Base clipping planes", 1024 * 768 * sizeof(simd_float2));
        run("makePlanes", 1024 * 768, 0, {basis, planes});
        run("cutFloor", low, 0, {origins, planes, body});
        capture("cloudclip1", body, n);
        Buf sdf = distance(.001f, 1, 32);
        capture("vdbfrompolygons2", sdf, n, 1);
        Buf fog = alloc(@"Wisp density A", low * sizeof(float));
        Buf raw = alloc(@"Clipped base density", low * sizeof(float));
        run("splitFog", low, 0, {origins, planes, basis, body, fog, raw});
        capture("cloudclip2", raw, low);
        raw = nil;
        capture("body", body, n);
        capture("volumenoisefog1", fog, low);
        Buf wind = alloc(@"Wisp displacement", low * sizeof(simd_half4));
        constexpr unsigned batch = 2048 * leafVoxelCount;
        for (unsigned i = 0; i < low; i += batch)
            run("sparseWind", std::min(batch, low - i), i, {origins, planes, flow, sdf, wind}, 1,
                [NSString stringWithFormat:@"Wind · voxel %u", i]);
        sdf = nil;
        Buf tmp = alloc(@"Wisp density B", low * sizeof(float));
        run("sparseTransport", low, low, {pages, origins, wind, fog, tmp}, 6);
        wind = nil;
        tmp = nil;
        capture("cloudwispynoise1", fog, low);
        capture("volumewrangle2", fog, low, 2);
        run("mergeFog", low, 0, {body, fog});
        capture("vdbcombine4", body, n);
        mark("wisps");
    }
    void finish() {
        Buf a = scalar(@"Sharpen blur A"), b = scalar(@"Sharpen blur B");
        for (int i = 0; i < 12; ++i) {
            run("blurLines", n / 8, 2 - i % 3, {pages, origins, i ? a : body, b}, 1,
                [NSString stringWithFormat:@"Blur %d · %c", i + 1, "ZYX"[i % 3]]);
            std::swap(a, b);
        }
        run("sharpenCloud", n, 0, {body, a});
        capture("HERO_CLOUD", body, n);
        mark("finish");
    }
    // The graph can yield between steps. The command line runs all of them.
    static constexpr unsigned buildSteps = 7;
    void build(unsigned step, const Path &root) {
        switch (step) {
        case 0:
            return raster(root);
        case 1:
            return profile(0);
        case 2:
            return billows();
        case 3:
            return billows(true);
        case 4:
            return profile(1);
        case 5:
            return wisps();
        case 6:
            return finish();
        default:
            throw std::logic_error("Invalid sparse build step");
        }
    }
    void releaseConstruction() { body = pages = origins = basis = flow = nil; }
    void pack() {
        atlas = atlasTexture(@"HERO_CLOUD · Volume atlas", n / leafVoxelCount,
                             MTLPixelFormatR32Float);
        peak = std::max<size_t>(peak, gpu.currentAllocatedSize);
        submit("packAtlas", [&](id<MTLComputeCommandEncoder> e) {
            [e setBuffer:pages offset:0 atIndex:0];
            [e setBuffer:origins offset:0 atIndex:1];
            [e setBuffer:body offset:0 atIndex:2];
            [e setTexture:atlas atIndex:0];
            [e dispatchThreads:MTLSizeMake(n / leafVoxelCount * tileVolume, 1, 1)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        });
        body = nil;
        mark("atlas");
    }
    cloud::Image draw(bool slice) {
        auto &preview = cloud::capture::Scopes::instance().preview;
        cloud::capture::Region region(preview);
        simd_uint2 size = slice ? simd_uint2{cropX, cropY} : simd_uint2{1296, 810};
        Settings settings{};
        settings.span = {cropX * spacing, cropY * spacing, cropZ * spacing, 0};
        settings.steps = {spacing / 2, spacing, slice ? (cropZ / 2 + .5f) / cropZ : -1.f, 0};
        const cloud::View view; // Default sun, shared with the viewer.
        settings.sunDirection = {view.sunDirection[0], view.sunDirection[1], view.sunDirection[2],
                                 0};
        settings.sunColor = {view.sunColor[0], view.sunColor[1], view.sunColor[2], 0};
        size_t bytes = size.x * size.y * 16;
        Buf pixels = alloc(@"Preview linear RGBA", bytes, nullptr, true);
        for (unsigned x = 0; x < size.x; x += 32) {
            submit(
                "render",
                [&](id<MTLComputeCommandEncoder> e) {
                    [e setBuffer:pixels offset:0 atIndex:0];
                    [e setBytes:&settings length:sizeof settings atIndex:1];
                    [e setBytes:&size length:sizeof size atIndex:2];
                    const simd_uint2 origin = {x, 0};
                    [e setBytes:&origin length:sizeof origin atIndex:3];
                    [e setBuffer:pages offset:0 atIndex:4];
                    [e setTexture:atlas atIndex:0];
                    [e dispatchThreads:MTLSizeMake(32, size.y, 1)
                        threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
                },
                [NSString stringWithFormat:@"%@ · column %u", slice ? @"Slice" : @"Preview", x],
                preview.queue);
        }
        cloud::Image img{size.x, size.y, {}};
        img.pixels.resize(size.x * size.y);
        memcpy(img.pixels.data(), pixels.contents, bytes);
        return img;
    }
};
} // namespace
#ifdef CAHOKIA_GRAPH_SPARSE
namespace cloud {
struct SparseGraph {
    CloudGPU gpu;
    Path key;
    unsigned next;
    explicit SparseGraph(const Path &root) : gpu(true), key(root) { next = 0; }
};
// Resolve logical stage names on the viewer's serial Metal queue. A click on
// an earlier stage never rewinds the construction state.
SparseBinding graphVolume(SparseCache &session, const std::string &path, GridInfo &info,
                          const std::function<bool()> &cancelled) {
    auto &cache = session.current;
    Path file(path), root = file.parent_path().parent_path().parent_path().parent_path();
    auto node = file.stem().string();
    if (!cache || cache->key != root) {
        cache.reset();
        cache = std::make_shared<SparseGraph>(root);
    }
    auto &g = cache->gpu;
    bool hit = g.stages.count(node);
    try {
        if (!hit) {
            capture::Region region(capture::Scopes::instance().generation);
            while (!g.stages.count(node)) {
                // Yield at a consistent checkpoint. A new camera or node can resume here.
                if (cancelled())
                    return {};
                @autoreleasepool {
                    if (cache->next == CloudGPU::buildSteps)
                        throw std::runtime_error("Unsupported sparse graph stage " + node);
                    g.build(cache->next, root);
                    if (cache->next + 1 == CloudGPU::buildSteps)
                        g.releaseConstruction();
                    ++cache->next;
                }
            }
        }
    } catch (...) {
        cache.reset();
        throw;
    }
    auto b = g.stages.at(node);
    info = {{"Stage", node},
            {"Backend", "Sparse Metal"},
            {"Storage", "8³ blocks + interpolation halo"},
            {"Visible blocks", std::to_string(b.blocks)},
            {"Cached stages", std::to_string(g.stages.size())},
            {"Atlas", b.atlas.pixelFormat == MTLPixelFormatR32Float ? "Float32" : "Float16"},
            {"Voxel size", "0.05"},
            {"Preview crop", "864 × 540 × 544"},
            {"Cache", hit ? "Resident" : "Generated"}};
    std::cerr << "Sparse " << node << (hit ? " resident" : " generated") << " blocks " << b.blocks
              << "\n";
    return b;
}
SparseBinding readBlocks(const std::string &path) {
    struct Block {
        int32_t at[3];
        _Float16 value[leafVoxelCount];
    };
    std::ifstream in(path, std::ios::binary);
    int32_t count = 0;
    in.read(reinterpret_cast<char *>(&count), sizeof count);
    if (!in || count < 1 || std::filesystem::file_size(path) != sizeof count + count * sizeof(Block))
        throw std::runtime_error("Invalid simulated frame");
    std::vector<Block> blocks(count);
    in.read(reinterpret_cast<char *>(blocks.data()), count * sizeof(Block));
    if (!in)
        throw std::runtime_error("Cannot read a simulated frame");

    auto gpu = capture::Scopes::instance().device;
    static id<MTLLibrary> library = sparseLibrary(gpu); // Keeps compiled pipelines between frames.
    auto pages = metal::makeBuffer(gpu, @"Frame page table", pageCount * sizeof(int),
                                   MTLResourceStorageModeShared);
    auto table = static_cast<int *>(pages.contents);
    memset(table, 0, pages.length);
    constexpr int shift[] = {(startX + biasX) / brick, (startY + biasY) / brick, (startZ + biasZ) / brick};
    auto page = [&](int x, int y, int z) {
        return size_t((x + shift[0]) * int(pagesY) + y + shift[1]) * pagesZ + z + shift[2];
    };
    std::vector<int> source(pageCount); // One past the index in blocks.
    std::vector<simd_int3> tiles;
    for (int i = 0; i < count; i++) {
        auto [x, y, z] = blocks[i].at;
        if (x < 0 || y < 0 || z < 0 || x >= cropX / brick || y > cropY / brick || z >= cropZ / brick)
            throw std::runtime_error("A simulated block lies outside the frame");
        source[page(x, y, z)] = i + 1;
        // Tiles also hold the first samples of the next blocks, so an empty
        // block before an occupied one still needs a tile.
        for (int n = 0; n < 8; n++) {
            simd_int3 q = {x - (n & 1), y - (n >> 1 & 1), z - (n >> 2)};
            if (q.x < 0 || q.y < 0 || q.z < 0 || table[page(q.x, q.y, q.z)])
                continue;
            tiles.push_back(q);
            table[page(q.x, q.y, q.z)] = int(tiles.size());
        }
    }
    auto size = MTLSizeMake(atlasWidth, atlasWidth, atlasDepth(unsigned(tiles.size())));
    auto atlas = metal::makeTexture3D(gpu, @"Frame atlas", size, MTLPixelFormatR16Float,
                                      MTLStorageModeShared);
    std::array<_Float16, tileVolume> texels;
    for (unsigned id = 0; id < tiles.size(); id++) {
        for (unsigned v = 0; v < tileVolume; v++) {
            int x = v % tile, y = v / tile % tile, z = v / (tile * tile);
            auto p = tiles[id];
            int b = source[page(p.x + x / brick, p.y + y / brick, p.z + z / brick)];
            texels[v] = b ? blocks[b - 1].value[(x % brick * brick + y % brick) * brick + z % brick]
                          : _Float16(0);
        }
        [atlas replaceRegion:MTLRegionMake3D(id % tilesAcross * tile, id / tilesAcross % tilesAcross * tile,
                                             id / tilesPerLayer * tile, tile, tile, tile)
                 mipmapLevel:0
                       slice:0
                   withBytes:texels.data()
                 bytesPerRow:tile * sizeof(_Float16)
               bytesPerImage:tile * tile * sizeof(_Float16)];
    }
    return {library, pages, atlas, unsigned(tiles.size())};
}
} // namespace cloud
#endif
int commandSparsePreview(int argc, char **argv) {
    @autoreleasepool {
        try {
            if (argc != 2)
                throw std::runtime_error("Expected a seed run directory");
            Path root = argv[1], dest = root / "Billowy/hero/chain";
            CloudGPU gpu(false);
            double generated;
            {
                cloud::capture::Region region(cloud::capture::Scopes::instance().generation);
                for (unsigned step = 0; step < CloudGPU::buildSteps; ++step)
                    @autoreleasepool {
                        gpu.build(step, root);
                    }
                generated = gpu.elapsed();
                @autoreleasepool {
                    gpu.pack();
                }
            }
            cloud::ui::savePNG(gpu.draw(false), (dest / "HERO_CLOUD.png").string());
            cloud::ui::savePNG(gpu.draw(true), (dest / "HERO_CLOUD.slice.png").string());
            std::cout << "regenerate_s " << generated << " preview_s " << gpu.elapsed() - generated
                      << " peak_metal_bytes " << gpu.peak << " blocks " << gpu.n / leafVoxelCount
                      << "\n";
        } catch (const std::exception &err) {
            std::cerr << err.what() << "\n";
            return 1;
        }
    }
    return 0;
}
