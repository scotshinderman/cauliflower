#ifdef RF01_VDB
#include "Commands.hpp"
#include "DensityVDB.hpp"
#include <filesystem>
#include <algorithm>
#include <cstdio>
#include <fstream>
#include <regex>
#include <iostream>
#include <stdexcept>
#include <cstring>
#include <string>
#include <vector>
namespace fs = std::filesystem;
// Convert only liquid frames. Keep all source files untouched and require
// a new destination, so a recording can never be silently replaced.
int commandConvert(int argc, char **argv) {
    if (argc != 3) {
        std::cerr << "Usage: RF01 convert RUN_DIRECTORY NEW_VDB_DIRECTORY\n";
        return 2;
    }
    try {
        std::vector<fs::path> frames;
        for (auto &entry : fs::directory_iterator(argv[1])) {
            auto path = entry.path();
            if (path.extension() == ".lwc" && entry.is_regular_file() &&
                path.stem().string().find_first_not_of("0123456789") == std::string::npos)
                frames.push_back(path);
        }
        if (frames.empty())
            throw std::runtime_error("No numeric .lwc frames found.");
        if (!fs::create_directory(argv[2]))
            throw std::runtime_error("Choose a new output directory.");
        size_t raw = 0, packed = 0;
        std::sort(frames.begin(), frames.end(), [](const fs::path &a, const fs::path &b) {
            return std::stoi(a.stem().string()) < std::stoi(b.stem().string());
        });
        std::ifstream meta(fs::path(argv[1]) / "run.json");
        std::string json((std::istreambuf_iterator<char>(meta)), {});
        bool bm = std::regex_search(json, std::regex(R"("case"\s*:\s*"BOMEX")"));
        int index = 0;
        for (auto &path : frames) {
            size_t bytes = fs::file_size(path);
            int n = bytes == 96 * 96 * 300 * 4 ? 96 : bytes == 192 * 192 * 300 * 4 ? 192 : 0;
            if (!n)
                throw std::runtime_error("Unexpected liquid frame size: " + path.string());
            std::vector<float> data(bytes / sizeof(float));
            std::ifstream file(path, std::ios::binary);
            if (!file.read((char *)data.data(), bytes))
                throw std::runtime_error("Cannot read " + path.string());
            char name[32];
            std::snprintf(name, sizeof name, "rf.%04d.vdb", index);
            auto output = fs::path(argv[2]) / name;
            density::Frame frame(n, std::stoi(path.stem().string()), index++, bm);
            frame.scalar("density", "kg/m^3", data.data());
            frame.save(output.c_str());
            auto decoded = density::read(output.c_str());
            if (decoded.size() != data.size() || memcmp(decoded.data(), data.data(), bytes))
                throw std::runtime_error("Verification failed: " + path.string());
            raw += bytes;
            packed += fs::file_size(output);
        }
        std::cout << frames.size() << " verified frames, " << raw << " raw bytes, " << packed
                  << " VDB bytes\n";
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
    return 0;
}
#endif
