#include "profiles.hpp"
#include <cstdio>
#include <stdexcept>

// snapshot() has synchronized the shared Metal buffers. Use double precision
// reductions over the entire horizontal plane, independent of the saved slice.
void profiles(FILE *file, const Sim &s, const Snapshot &f) {
    const auto *m = (const float *)s.m.contents;
    const auto *a = (const float *)s.a.contents;
    const auto *l = (const Level *)s.levels.contents;
    if (f.t == 0)
        fprintf(file, "seconds,lwp_g_m2,z_face_m,z_cell_m,w_mean,w_mean2,w_variance,qt_g_kg,thetal_K\n");
    const int H = s.H, dz = s.bomex ? 10 : 5;
    for (int k = 0; k < Z; k++) {
        double sw = 0, sq = 0, water = 0, theta = 0;
        for (int i = k * H; i < (k + 1) * H; i++) {
            double w = double(m[4 * i + 2]) / l[k].upper;
            sw += w;
            sq += w * w;
            theta += a[i * 2];
            water += a[i * 2 + 1];
        }
        double mean = sw / H, second = sq / H;
        fprintf(file, "%.0f,%.7f,%d,%.1f,%.10g,%.10g,%.10g,%.8f,%.8f\n", f.t, f.mean, (k + 1) * dz,
                (k + .5) * dz, mean, second, second - mean * mean, 9 + water / H, 289 + theta / H);
    }
    if (fflush(file) || ferror(file))
        throw std::runtime_error("profile output");
}
