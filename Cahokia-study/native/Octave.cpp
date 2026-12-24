#include "BillowyNoise.hpp"
#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string>

using namespace billowy;
struct Stats {
    double square = 0, peak = 0;
    size_t count = 0, outliers = 0;
    void add(double x) {
        if (!std::isfinite(x))
            throw std::runtime_error("Nonfinite measurement");
        square += x * x;
        peak = std::max(peak, std::abs(x));
        count++;
        outliers += std::abs(x) > 1e-6;
    }
    double rms() const { return std::sqrt(square / count); }
    void print() const {
        std::cout << "{\"rms\":" << rms() << ",\"max\":" << peak << ",\"above1e-6\":" << outliers
                  << "}";
    }
};
int commandOctave(int argc, char **argv) {
    try {
        if (argc != 3)
            throw std::runtime_error("Cahokia octave basis.bin capture_dir");
        XNoise4 noise(argv[1]);
        std::filesystem::path dir(argv[2]);
        bool pass = true;
        std::cout << std::setprecision(10) << "{\n";
        for (std::string name : {"probe", "layer0", "layer10", "validation"}) {
            std::ifstream in(dir / (name + ".bin"), std::ios::binary);
            std::ofstream out(dir / (name + ".csv"));
            out << "x,y,z,w,houdini,native,legacy,hDx,hDy,hDz,hDw,nDx,nDy,nDz,nDw\n"
                << std::setprecision(9);
            Stats value, deriv, legacy;
            float row[9];
            while (in.read(reinterpret_cast<char *>(row), sizeof row)) {
                V p = {row[0], row[1], row[2], row[3]};
                for (int i = 0; i < 4; i++)
                    if (!(std::abs(p[i]) < 1e6f))
                        throw std::runtime_error("Invalid coordinates");
                Sample s = noise(p);
                float old = .5f + simplex(p).value;
                value.add(s.value - row[4]);
                legacy.add(old - row[4]);
                for (int i = 0; i < 4; i++)
                    deriv.add(s.gradient[i] - row[5 + i]);
                for (int i = 0; i < 5; i++)
                    out << row[i] << ',';
                out << s.value << ',' << old;
                for (int i = 5; i < 9; i++)
                    out << ',' << row[i];
                for (int i = 0; i < 4; i++)
                    out << ',' << s.gradient[i];
                out << '\n';
            }
            if (!value.count || !in.eof() || in.gcount() || !out)
                throw std::runtime_error("Invalid capture or output " + name);
            if (name != "probe")
                std::cout << ",\n";
            std::cout << "  \"" << name << "\":{\"count\":" << value.count << ",\"value\":";
            value.print();
            std::cout << ",\"gradientComponent\":";
            deriv.print();
            std::cout << ",\"legacy\":";
            legacy.print();
            std::cout << "}";
            pass &= value.rms() < 1e-6 && deriv.rms() < 5e-5;
        }
        std::cout << "\n}\n";
        return pass ? 0 : 1;
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
}
