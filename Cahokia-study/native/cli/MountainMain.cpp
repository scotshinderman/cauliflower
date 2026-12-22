#include "Fog.hpp"
#include "Mountain.hpp"
#include <cmath>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <stdexcept>

// Low-level worker. mountain.py supplies named cases and writes the manifest.
// Only the reference-independent coefficients and input points enter apply().
int commandMountain(int argc, char **argv) {
    try {
        if (argc < 11 || argc > 13)
            throw std::runtime_error("Use mountain.py to supply the node inputs");
        const bool legacy = std::string(argv[1]) == "legacy";
        auto input = basic::readPoints(argv[3]);
        basic::Terrain t{std::stof(argv[5]), std::stof(argv[6]), std::stof(argv[7]),
                         std::stof(argv[8]), std::stoi(argv[9]), std::stoi(argv[10]) != 0};
        if (!(t.element >= .01f && t.element <= 1000 && t.amplitude >= 0 && t.amplitude <= 100 &&
              t.roughness >= 0 && t.roughness <= 1 && t.lacunarity >= 1.8f && t.lacunarity <= 3 &&
              t.octaves >= 0 && t.octaves <= 12))
            throw std::runtime_error("Unsupported terrain parameters");
        for (auto p : input)
            if (!(std::abs(p.x) < 1000 && std::abs(p.y) < 1000 && std::abs(p.z) < 1000 && p.r > 0 &&
                  p.r < 100))
                throw std::runtime_error("Invalid point");
        basic::Parameters old;
        old.amplitude = t.amplitude;
        old.element = t.element;
        auto result =
            legacy ? basic::legacyMountain(input, old) : basic::Mountain(argv[2]).apply(input, t);
        std::ofstream out(argv[4]);
        out << std::setprecision(9);
        for (auto p : result)
            out << p.x << " " << p.y << " " << p.z << " " << p.r << "\n";
        out.close();
        if (!out)
            throw std::runtime_error("Could not write output points");
        if (argc >= 12) {
            auto density = basic::fog::raster(result, 1);
            openvdb::io::File file(argv[11]);
            file.write(openvdb::GridPtrVec{density});
            file.close();
            if (argc == 12)
                return 0;
            auto e = basic::fog::measure(*basic::fog::read(argv[12]), *density);
            std::cout << std::setprecision(16) << "{\"overlap\":" << e.overlap
                      << ",\"mae\":" << e.mean << ",\"max\":" << e.maximum << "}\n";
        }
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
    return 0;
}
