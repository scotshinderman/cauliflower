// One-time local calibration using public HDK noise derivatives. Does not
// read the input cloud or any of the comparison points.
#include <UT/UT_PNoise.h>

#include <array>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string_view>

namespace {

constexpr int kLatticeSize = 8192;
constexpr std::string_view kMagic = "FLOW3D01";

using Gradient = std::array<float, 9>;
using AxisTable = std::array<std::array<uint16_t, kLatticeSize>, 3>;
using GradientTable = std::array<Gradient, kLatticeSize>;

Gradient SampleGradient(int x, int y, int z) {
    float value[3];
    Gradient gradient{};
    UT_PNoise::at3D(value,
                    gradient.data(),
                    gradient.data() + 3,
                    gradient.data() + 6,
                    static_cast<float>(x),
                    static_cast<float>(y),
                    static_cast<float>(z));
    return gradient;
}

std::map<Gradient, int> BuildGradientIndex() {
    std::map<Gradient, int> index;
    for (int x = 0; x < kLatticeSize; ++x) {
        index.emplace(SampleGradient(x, 0, 0), x);
    }
    if (index.size() != kLatticeSize) {
        throw std::runtime_error("Unexpected gradient period");
    }
    return index;
}

struct Basis {
    AxisTable axis;
    GradientTable gradient;
};

Basis BuildBasis(const std::map<Gradient, int>& index) {
    // Each independent Y translation doubles the set of lattice gradients.
    // Assign a bit for each translation to get 13-bit coordinates. The
    // labels need only be consistent across axes, not match an SDK seed.
    std::array<int, kLatticeSize> xCoordinates{};
    std::array<int, kLatticeSize> labels{};
    labels.fill(-1);
    labels[0] = 0;

    int size = 1;
    for (int y = 1; y < kLatticeSize && size < kLatticeSize; ++y) {
        if (labels.at(index.at(SampleGradient(0, y, 0))) >= 0) {
            continue;
        }
        for (int k = 0; k < size; ++k) {
            int x = index.at(SampleGradient(xCoordinates[k], y, 0));
            if (labels[x] >= 0) {
                throw std::runtime_error("Overlapping translation");
            }
            xCoordinates[size + k] = x;
            labels[x] = size + k;
        }
        size *= 2;
    }
    if (size != kLatticeSize) {
        throw std::runtime_error("Incomplete basis");
    }

    Basis basis{};
    for (int i = 0; i < kLatticeSize; ++i) {
        basis.axis[0][i] = static_cast<uint16_t>(labels[i]);
        basis.axis[1][i] =
            static_cast<uint16_t>(labels[index.at(SampleGradient(0, i, 0))]);
        basis.axis[2][i] =
            static_cast<uint16_t>(labels[index.at(SampleGradient(0, 0, i))]);
        basis.gradient[i] = SampleGradient(xCoordinates[i], 0, 0);
    }
    return basis;
}

void VerifyMixedAxes(const Basis& basis) {
    for (int i = 0; i < kLatticeSize; ++i) {
        int x = i;
        int y = (i * 73 + 141) & (kLatticeSize - 1);
        int z = (i * 251 + 22) & (kLatticeSize - 1);
        int hash = basis.axis[0][x] ^ basis.axis[1][y] ^ basis.axis[2][z];
        if (basis.gradient[hash] != SampleGradient(x, y, z)) {
            throw std::runtime_error("Mixed-axis check failed");
        }
    }
}

void WriteBasis(const char* path, const Basis& basis) {
    std::ofstream output(path, std::ios::binary);
    if (!output) {
        throw std::runtime_error("Could not open output");
    }
    output.write(kMagic.data(), kMagic.size());
    output.write(reinterpret_cast<const char*>(basis.axis.data()),
                 sizeof(basis.axis));
    output.write(reinterpret_cast<const char*>(basis.gradient.data()),
                 sizeof(basis.gradient));
    output.close();
    if (!output) {
        throw std::runtime_error("Write failed");
    }
}

}  // namespace

int main(int argc, char** argv) {
    try {
        if (argc != 2) {
            throw std::runtime_error("export_flow basis.bin");
        }
        UT_PNoise::initNoise();

        const std::map<Gradient, int> index = BuildGradientIndex();
        const Basis basis = BuildBasis(index);
        VerifyMixedAxes(basis);
        WriteBasis(argv[1], basis);

        std::cout << kLatticeSize << " mixed-axis checks passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
