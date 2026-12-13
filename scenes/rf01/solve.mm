#include "integrate.hpp"
#include "profiles.hpp"
#include "capture.hpp"
int main(int argc, char **argv) {
    @autoreleasepool {
        Sim s(N == 192 ? @"fine.metal" : @"all.metal");
        s.inversion = getenv("RF01_INVERSION") != nullptr;
        s.test();
        s.verify();
        if (argc < 3)
            return 0;
        FILE *file = fopen(argv[2], "wb");
        if (!file)
            return 2;
        FILE *prof = argc > 3 ? fopen(argv[3], "w") : nullptr;
        if (argc > 3 && !prof)
            return 3;
        const char *folder = argc > 4 ? argv[4] : nullptr;
        auto start = std::chrono::steady_clock::now();
        integrate(s, atoi(argv[1]), [&](const Snapshot &f) {
            if (fwrite(&f, sizeof f, 1, file) != 1)
                throw std::runtime_error("write failed");
            fflush(file);
            if (prof)
                profiles(prof, s, f);
            if (folder && (int(f.t) % 300 == 0 || (f.t >= 2400 && f.t <= 5400)))
                capture(folder, s, f);
            printf("%.0f %.3f %.4f %.4f %.3g %.2f\n", f.t, f.mean, f.sd, f.peak, s.div,
                   std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count());
            fflush(stdout);
            return true;
        });
        if (prof)
            fclose(prof);
        fclose(file);
        return 0;
    }
}
