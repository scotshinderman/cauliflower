// Headless seed-999 shot. Both passes use the same grid, preview and display
// settings. Only the additional surface displacement changes with --buds.
#include "HeroVolume.hpp"
#include "ResourcePaths.hpp"
#import <Foundation/Foundation.h>
#include <charconv>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string_view>

namespace {
namespace fs = std::filesystem;

int intervals(std::string_view arg) {
    int n = 0;
    const char *end = arg.data() + arg.size();
    auto result = std::from_chars(arg.data(), end, n);
    if (result.ec != std::errc{} || result.ptr != end || n < 1 || n > 9999)
        throw std::runtime_error("Expected 1 to 9999 intervals");
    return n;
}

void saveFrame(const cloud::Image &frame, const fs::path &out, int index) {
    char name[32];
    std::snprintf(name, sizeof name, "%04d.ppm", index);
    auto rgb = frame.rgb(0, .75f);
    std::ofstream file(out / name, std::ios::binary);
    file << "P6\n" << frame.width << " " << frame.height << "\n255\n";
    file.write(reinterpret_cast<const char *>(rgb.data()), rgb.size());
    file.close();
    if (!file)
        throw std::runtime_error("Cannot write " + (out / name).string());
    std::cout << name << std::endl;
}

void render(const fs::path &input, const fs::path &out, int steps, bool buds) {
    fs::create_directories(out);
    cloud::Renderer gpu(cloud::resourceDirectory());
    gpu.upload(cloud::heroVolume(input.string()));
    cloud::View view{1152};
    auto original = gpu.draw(view);
    view.buds = buds;
    for (int i = 0; i <= steps; ++i) {
        @autoreleasepool {
            view.shoulder = float(i) / steps;
            auto frame = gpu.draw(view);
            if (i == 0 && frame.pixels != original.pixels)
                throw std::runtime_error("Frame zero does not match static render");
            saveFrame(frame, out, i);
        }
    }
}
} // namespace

int commandShoulder(int argc, char **argv) {
    @autoreleasepool {
        try {
            bool buds = argc == 5 && std::string_view(argv[4]) == "--buds";
            if (argc != 4 && !buds)
                throw std::runtime_error("Cahokia shoulder HERO_CLOUD.vdb OUT intervals [--buds]");
            render(argv[1], argv[2], intervals(argv[3]), buds);
        } catch (const std::exception &e) {
            std::cerr << e.what() << std::endl;
            return 1;
        }
    }
    return 0;
}
