// Orthographic previews with a shared world-space frame, independent of
// active bounds. Keep the same render settings for every pair.
#include "Fog.hpp"
#include "HeroVolume.hpp"
#include "ResourcePaths.hpp"
#include "Sparse.hpp"
#import <Cocoa/Cocoa.h>
#include <filesystem>
#include <iostream>
#include <tbb/parallel_for.h>

static void save(const cloud::Image &image, std::string path) {
    auto rgb = image.rgb();
    auto rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil
                                                       pixelsWide:image.width
                                                       pixelsHigh:image.height
                                                    bitsPerSample:8
                                                  samplesPerPixel:3
                                                         hasAlpha:NO
                                                         isPlanar:NO
                                                   colorSpaceName:NSDeviceRGBColorSpace
                                                      bytesPerRow:image.width * 3
                                                     bitsPerPixel:24];
    memcpy(rep.bitmapData, rgb.data(), rgb.size());
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (![png writeToFile:[NSString stringWithUTF8String:path.c_str()] atomically:YES])
        throw std::runtime_error("Cannot write " + path);
}
int commandBillowyPreview(int argc, char **argv) {
    @autoreleasepool {
        try {
            if (argc < 2)
                throw std::runtime_error("Supply VDB paths");
            cloud::Renderer gpu(cloud::resourceDirectory());
            bool hero = std::string(argv[1]) == "--hero";
            for (int i = hero ? 2 : 1; i < argc; i++)
                @autoreleasepool {
                    std::string name = argv[i];
                    if (hero) {
                        gpu.upload(cloud::heroVolume(name));
                        save(gpu.draw({1296}), name + ".png");
                        save(gpu.draw({864, -1, 272.5f / 544}), name + ".slice.png");
                        continue;
                    }
                    auto src = basic::fog::read(name);
                    cloud::Grid g{800, 500, 450, .48};
                    cloud::Volume v{g, std::vector<float>(g.count())};
                    auto box = src->evalActiveVoxelBoundingBox();
                    if (!openvdb::CoordBBox({-400, -100, -225}, {399, 399, 224}).isInside(box))
                        throw std::runtime_error("Input exceeds fixed comparison frame");
                    tbb::parallel_for(box.min().x(), box.max().x() + 1, [&](int x) {
                        auto acc = src->getConstAccessor();
                        for (int y = box.min().y(); y <= box.max().y(); y++)
                            for (int z = box.min().z(); z <= box.max().z(); z++)
                                v.density[((z + 225) * 500 + y + 100) * 800 + x + 400] =
                                    acc.getValue({x, y, z});
                    });
                    src.reset();
                    gpu.upload(std::move(v));
                    save(gpu.draw({1200}), name + ".png");
                    save(gpu.draw({800, -1, 225.5f / 450}), name + ".slice.png");
                }
        } catch (const std::exception &e) {
            std::cerr << e.what() << "\n";
            return 1;
        }
    }
    return 0;
}

int commandSparsePreview(int argc, char **argv) {
    @autoreleasepool {
        try {
            if (argc != 2)
                throw std::runtime_error("Expected a seed run directory");
            std::filesystem::path root = argv[1], dest = root / "Billowy/hero/chain";
            auto res = cloud::renderSparsePreview(root.string());
            save(res.shaded, (dest / "HERO_CLOUD.png").string());
            save(res.slice, (dest / "HERO_CLOUD.slice.png").string());
            std::cout << "regenerate_s " << res.generateSeconds << " preview_s "
                      << res.totalSeconds - res.generateSeconds << " peak_metal_bytes "
                      << res.peakMetalBytes << " blocks " << res.blocks << "\n";
        } catch (const std::exception &err) {
            std::cerr << err.what() << "\n";
            return 1;
        }
    }
    return 0;
}
