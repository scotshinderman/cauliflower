#include "Tall.hpp"
#include <array>
#include <iostream>
#include <cmath>

// A periodic, divergence-free shear plus a known MAC pressure gradient.
// The potential contains a horizontal zero mode and a high frequency mode.
int main() {
    @autoreleasepool {
        try {
            constexpr int n = 256, nz = 64;
            Tall projection(nz);
            auto potential = [](int x, int y, int z) {
                double a = 2 * M_PI / n;
                return float(std::cos(M_PI * (z + .5) / nz) *
                                 (2 + std::sin(x * a) * std::cos(y * a * 3)) +
                             .15 * std::cos(x * a * 37) * std::sin(y * a * 92));
            };
            std::array<id<MTLBuffer>, 3> faces;
            float *v[3];
            for (unsigned k = 0; k < 3; k++) {
                unsigned count = n * n * nz + (k == 2 ? n * n : n * nz);
                faces[k] = [projection.gpu.device newBufferWithLength:4 * count
                                                              options:MTLResourceStorageModeShared];
                v[k] = static_cast<float *>(faces[k].contents);
            }
            for (int z = 0; z < nz; z++)
                for (int y = 0; y < n; y++)
                    for (int x = 0; x < n; x++) {
                        int i = x + n * (y + n * z), a = i + i / n, b = i + n * z;
                        float p = potential(x, y, z);
                        v[0][a] =
                            p - potential((x + n - 1) % n, y, z) + .25f * std::sin(y * 2 * M_PI / n);
                        v[1][b] = p - potential(x, (y + n - 1) % n, z);
                        v[2][i] = z ? p - potential(x, y, z - 1) : 0;
                        if (!x)
                            v[0][a + n] = v[0][a];
                        if (!y)
                            v[1][b + n * n] = v[1][b];
                        if (!z)
                            v[2][i + n * n * nz] = 0;
                    }
            auto div = projection.project(faces);
            double err = 0;
            for (int i = 0; i < n * n * nz; i++) {
                int a = i + i / n, b = i + (i / (n * n)) * n, y = i / n % n;
                err = std::max(err, std::abs(v[0][a] - .25 * std::sin(y * 2 * M_PI / n)));
                err = std::max(err, double(std::abs(v[1][b])));
                err = std::max(err, double(std::abs(v[2][i])));
                if (i % n == 0 && v[0][a] != v[0][a + n])
                    return 2;
                if (!y && v[1][b] != v[1][b + n * n])
                    return 3;
                if (i < n * n && (v[2][i] != 0 || v[2][i + n * n * nz] != 0))
                    return 4;
            }
            std::cout << "max gradient error " << err << " peak divergence " << div << "\n";
            return err < 2.e-5 && div < 1.e-5 ? 0 : 1;
        } catch (const std::exception &e) {
            std::cerr << e.what() << "\n";
            return 1;
        }
    }
}
