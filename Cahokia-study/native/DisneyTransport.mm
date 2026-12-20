#include "NetworkVolume.hpp"
#import <Foundation/Foundation.h>
#include <fstream>
#include <iostream>
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3 && argc != 4)
            return 2;
        try {
            cloud::Renderer gpu(CAHOKIA_DIR);
            std::string dir = argv[2];
            if (std::string(argv[1]) == "--studio" || std::string(argv[1]) == "--path") {
                // Load the exported half-VDB preview without rebuilding it.
                std::ifstream file(dir + "/density.vol", std::ios::binary);
                cloud::Grid g{800, 500, 602, .416666667 * (1225. / 736.) * 4 / 1.62};
                cloud::Volume v{g, std::vector<float>(g.count())};
                file.seekg(48);
                if (!file.read((char *)v.density.data(), 4 * g.count()))
                    return 3;
                gpu.upload(std::move(v));
                if (std::string(argv[1]) == "--path") {
                    gpu.studioPath(CAHOKIA_DIR, argc == 4 ? std::stoul(argv[3]) : 512,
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
                                           image.write(dir + "/path");
                                   })
                        .write(dir + "/path");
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
