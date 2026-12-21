#include "NetworkVolume.hpp"
#include "HeroVolume.hpp"
#import <Foundation/Foundation.h>
#include <charconv>
#include <fstream>
#include <string_view>
#include <iostream>
static unsigned sampleCount(std::string_view arg) {
    unsigned n = 0;
    auto end = arg.data() + arg.size();
    auto result = std::from_chars(arg.data(), end, n);
    if (result.ec != std::errc{} || result.ptr != end || n == 0 || n > 65536)
        throw std::runtime_error("Expected 1 to 65536 samples per pixel");
    return n;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 3 || argc > 5)
            return 2;
        try {
            cloud::Renderer gpu(CAHOKIA_DIR);
            std::string dir = argv[2];
            const std::string mode = argv[1];
            if (mode == "--hero") {
                if (argc != 5) throw std::runtime_error("Use --hero OUT HERO_CLOUD.vdb SAMPLES");
                auto v = cloud::heroVolume(argv[3]);
                // Match the Disney preview's horizontal window. Keep the same
                // native crop and uniform scale for both studio renderers.
                v.grid.spacing = .416666667 * (1225. / 736.) * 4 / 1.62 * 800 / v.grid.nx;
                gpu.upload(std::move(v));
                cloud::View view{666};
                view.transport = 4;
                gpu.draw(view).write(dir + "/studio");
                gpu.studioPath(CAHOKIA_DIR, sampleCount(argv[4]),
                               [&](unsigned n, const cloud::Image &image) {
                                   if (n%64==0 || n==8) image.write(dir + "/path");
                                   std::cout << n << " spp" << std::endl;
                               }).write(dir + "/path");
                return 0;
            }
            const bool trace = mode == "--path" || mode == "--path-no-ground";
            if (mode == "--studio" || trace) {
                // Load the exported half-VDB preview without rebuilding it.
                std::ifstream file(dir + "/density.vol", std::ios::binary);
                cloud::Grid g{800, 500, 602, .416666667 * (1225. / 736.) * 4 / 1.62};
                cloud::Volume v{g, std::vector<float>(g.count())};
                file.seekg(48);
                if (!file.read((char *)v.density.data(), 4 * g.count()))
                    return 3;
                gpu.upload(std::move(v));
                if (trace) {
                    const bool ground = mode == "--path";
                    const auto output = dir + (ground ? "/path" : "/path-no-ground");
                    gpu.studioPath(CAHOKIA_DIR, argc == 4 ? sampleCount(argv[3]) : 512,
                                   [&](unsigned n, const cloud::Image &image) {
                                       double indirect = 0, L = 0;
                                       for (auto pixel : image.pixels) {
                                           indirect += pixel[3];
                                           L += pixel[1];
                                       }
                                       std::cout << n << " spp, green " << L / image.pixels.size()
                                                 << " indirect " << indirect / image.pixels.size()
                                                 << std::endl;
                                       if (n % 32 == 0 || n == 8)
                                           image.write(output);
                                   }, ground)
                        .write(output);
                    return 0;
                }
                cloud::View view{666};
                view.transport = 4;
                gpu.draw(view).write(dir + "/studio");
                return 0;
            }
            auto result = network::render(argv[1], true, gpu, dir);
            result.shaded.write(dir + "/viewer");
            for (int mode = 1; mode <= 3; mode++) {
                cloud::View v{800};
                v.transport = mode;
                auto image = gpu.draw(v);
                std::ofstream f(dir + "/metal" + std::to_string(mode) + ".rgba", std::ios::binary);
                f.write((char *)image.pixels.data(), image.pixels.size() * sizeof(image.pixels[0]));
                f.close();
                if (!f)
                    throw std::runtime_error("Failed to write transport pass");
            }
        } catch (const std::exception &e) {
            std::cerr << e.what() << "\n";
            return 1;
        }
    }
}
