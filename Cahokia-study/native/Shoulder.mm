#include "HeroVolume.hpp"
#import <Foundation/Foundation.h>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string_view>

int main(int argc, char **argv) {
    @autoreleasepool {
        try {
            if (argc != 4 && !(argc == 5 && std::string_view(argv[4]) == "--buds"))
                throw std::runtime_error("hero_shoulder HERO_CLOUD.vdb OUT intervals [--buds]");
            int steps = std::stoi(argv[3]);
            if (steps < 1 || steps > 9999) return 2;
            std::filesystem::path out(argv[2]);
            std::filesystem::create_directories(out);
            cloud::Renderer gpu(CAHOKIA_DIR);
            gpu.upload(cloud::heroVolume(argv[1]));
            cloud::View view{1152};
            view.buds = argc == 5;
            auto original = gpu.draw(view);
            for (int i=0; i<=steps; ++i) @autoreleasepool {
                view.shoulder = float(i)/steps;
                auto frame = gpu.draw(view);
                if (!i && frame.pixels != original.pixels)
                    throw std::runtime_error("Frame zero does not match static render");
                auto rgb = frame.rgb(0, .75f);
                char name[32];
                snprintf(name,sizeof name,"%04d.ppm",i);
                std::ofstream f(out/name,std::ios::binary);
                f << "P6\n" << frame.width << " " << frame.height << "\n255\n";
                f.write((const char*)rgb.data(),rgb.size());
                if (!f) throw std::runtime_error("Frame write failed");
                std::cout << name << std::endl;
            }
        } catch (const std::exception &e) {
            std::cerr << e.what() << std::endl;
            return 1;
        }
    }
}
