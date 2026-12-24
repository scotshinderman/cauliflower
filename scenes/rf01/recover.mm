#ifdef RF01_VDB
#include "Checkpoint.hpp"
#include "Commands.hpp"
#include "DensityVDB.hpp"
#include <cmath>
#include <filesystem>
#include <cstdio>
#include <fstream>
#include <stdexcept>
#include <vector>
namespace fs = std::filesystem;
// Recover only the velocity actually present at a checkpoint. Do not infer
// flow from rendered density or humidity or launch a second simulation.
int commandFaces(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 4) {
            fprintf(stderr, "RF01 faces NEW_DIRECTORY START.rf01 END.rf01 [...]\n");
            return 2;
        }
        try {
            if (!fs::create_directory(argv[1]))
                throw std::runtime_error("Use a new folder");
            int previous = -1;
            for (int j = 2; j < argc; j++) {
                std::ifstream in(argv[j], std::ios::binary);
                auto h = rfio::readHeader(in);
                if (h.time <= previous)
                    throw std::runtime_error("Checkpoints must be chronological");
                previous = h.time;
                float levels[300][4];
                rfio::block(in, levels, sizeof levels);
                const int n = h.width, plane = n * n, cells = plane * 300;
                std::vector<float> u(cells), v(cells), w(cells);
                double rms = 0;
                {
                    std::vector<float> mass(cells * 4);
                    rfio::block(in, mass.data(), mass.size() * sizeof(float));
                    for (int i = 0; i < cells; i++) {
                        auto l = levels[i / plane];
                        u[i] = mass[4 * i] / l[0];
                        v[i] = mass[4 * i + 1] / l[0];
                        w[i] = mass[4 * i + 2] / l[1];
                        if (i / plane < 160)
                            rms += double(w[i]) * w[i];
                    }
                }
                density::Frame frame(n, h.time, j - 2, h.version == 2);
                frame.velocity(u.data(), v.data(), w.data());
                char name[48];
                snprintf(name, sizeof name, "rf.%04d.vdb", j - 2);
                frame.save((fs::path(argv[1]) / name).c_str());
                printf("%s t=%d rms(w below 800m)=%.4f m/s\n", name, h.time, sqrt(rms / (plane * 160)));
                fflush(stdout);
            }
        } catch (const std::exception &e) {
            fprintf(stderr, "%s\n", e.what());
            return 1;
        }
    }
    return 0;
}
#endif
