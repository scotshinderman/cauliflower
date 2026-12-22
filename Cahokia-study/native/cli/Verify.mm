#include "Basic.hpp"
#include "ResourcePaths.hpp"
#import <Foundation/Foundation.h>
#include <iostream>
#include <stdexcept>
int commandVerify(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3)
            return 2;
        try {
            cloud::Renderer renderer(cloud::resourceDirectory());
            std::string dir = argv[1];
            auto pts = basic::generate({});
            basic::Parameters defaults;
            defaults.amplitude = 0;
            auto still = basic::mountain(pts, defaults);
            defaults.amplitude = 3;
            auto displaced = basic::mountain(pts, defaults);
            for (size_t i = 0; i < pts.size(); ++i) {
                if (pts[i].y < pts[i].r || still[i].x != pts[i].x || still[i].z != pts[i].z ||
                    displaced[i].y != pts[i].y || displaced[i].r != pts[i].r)
                    throw std::runtime_error("Invalid particle attributes");
            }
            for (int i : {0, 1, 2, 3, 4}) {
                basic::Parameters preset;
                if (getenv("UNFITTED"))
                    preset.seed = 31;
                auto pair = basic::compare(i > 2 ? i - 2 : i, i > 2, false, preset, dir, renderer);
                std::cout << i << " " << pair.stats << std::endl;
                std::string path = std::string(argv[2]) + "/" + std::to_string(i);
                pair.reference.write(path + "-H");
                pair.native.write(path + "-N");
                if (i == 4 && (pair.reference.pixels != pair.native.pixels ||
                               pair.stats.find("max 0.000e+00") == std::string::npos))
                    throw std::runtime_error("Shared-input fog mismatch");
            }
        } catch (const std::exception &e) {
            std::cerr << e.what() << "\n";
            return 1;
        }
    }
    return 0;
}
