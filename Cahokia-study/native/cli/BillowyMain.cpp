#include "Billowy.hpp"
#include <chrono>
#include <filesystem>
#include <iomanip>
#include <iostream>

// Sum density in voxel units. Tiles contribute their entire voxel count.
static double mass(const billowy::Grid &g) {
    double total = 0;
    for (auto it = g.cbeginValueOn(); it; ++it) {
        if (!std::isfinite(*it) || *it < 0)
            throw std::runtime_error("Invalid density");
        total += *it * double(it.getVoxelCount());
    }
    return total;
}
int commandBillowy(int argc, char **argv) {
    try {
        if (argc < 4 || argc > 5)
            throw std::runtime_error("Cahokia billowy STAGE INPUT.vdb OUTPUT.vdb [EXPECTED.vdb]");
        using namespace basic::fog;
        std::string stage = argv[1];
        // Reading an OpenVDB file may leave deferred leaf data mapped.
        // Never overwrite a live input or a reference through an alias.
        namespace fs = std::filesystem;
        if (stage != "measure" && fs::exists(argv[3]) &&
            (fs::equivalent(argv[2], argv[3]) || (argc == 5 && fs::equivalent(argv[3], argv[4]))))
            throw std::runtime_error("Output aliases an input or reference");
        auto input = read(argv[2]);
        Grid::Ptr result;
        auto start = std::chrono::steady_clock::now();
        bool existing = stage == "measure";
        if (existing)
            result = read(argv[3]);
        else if (stage == "clip5") {
            result = input->deepCopy();
            billowy::clip5(*result);
        } else if (stage == "profile1" || stage == "profile3")
            result = billowy::profile(*input, stage == "profile3");
        else if (stage == "billowy2" || stage == "billowy3")
            result = billowy::displace(*input, stage == "billowy3");
        else
            throw std::runtime_error("Unknown stage " + stage);
        double seconds =
            std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
        if (!existing) {
            openvdb::io::File out(argv[3]);
            out.write(openvdb::GridPtrVec{result});
            out.close();
        }
        std::ostringstream log;
        log << std::setprecision(12) << "{\"stage\":\"" << stage << "\",\"seconds\":" << seconds
            << ",\"active\":" << result->activeVoxelCount();
        if (argc == 5) {
            auto expected = read(argv[4]);
            if (expected->transform() != result->transform())
                throw std::runtime_error("Transform mismatch");
            if (input->transform() != expected->transform())
                throw std::runtime_error("Input transform mismatch");
            auto e = measure(*expected, *result);
            auto baseline = measure(*expected, *input);
            double refMass = mass(*expected);
            if (expected->empty() || !std::isfinite(e.overlap) || refMass <= 0)
                throw std::runtime_error("Empty comparison");
            log << ",\"unchanged_overlap\":" << baseline.overlap
                << ",\"mass_ratio\":" << mass(*result) / refMass;
            log << ",\"overlap\":" << e.overlap << ",\"mae\":" << e.mean
                << ",\"max\":" << e.maximum;
        }
        std::cout << log.str() << "}\n";
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
    return 0;
}
