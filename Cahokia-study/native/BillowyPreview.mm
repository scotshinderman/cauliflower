// Orthographic previews with a shared world-space frame, independent of
// active bounds. Keep the same render settings for every pair.
#include "Bitmap.hpp"
#include "Fog.hpp"
#include "HeroVolume.hpp"
#import <Cocoa/Cocoa.h>
#include <iostream>
#include <tbb/parallel_for.h>

using cloud::ui::savePNG;

int commandBillowyPreview(int argc, char **argv) {
    @autoreleasepool {
        try {
            if (argc < 2)
                throw std::runtime_error("Supply VDB paths");
            cloud::Renderer gpu;
            bool hero = std::string(argv[1]) == "--hero";
            for (int i = hero ? 2 : 1; i < argc; i++)
                @autoreleasepool {
                    std::string name = argv[i];
                    if (hero) {
                        gpu.upload(cloud::heroVolume(name));
                        savePNG(gpu.draw({1296}), name + ".png");
                        savePNG(gpu.draw({864, -1, 272.5f / 544}), name + ".slice.png");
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
                    savePNG(gpu.draw({1200}), name + ".png");
                    savePNG(gpu.draw({800, -1, 225.5f / 450}), name + ".slice.png");
                }
        } catch (const std::exception &e) {
            std::cerr << e.what() << "\n";
            return 1;
        }
    }
    return 0;
}
