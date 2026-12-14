#include "integrate.hpp"
#include "capture.hpp"
#include "Motion.hpp"
#include "Particles.hpp"
#include <filesystem>
using namespace growth;
namespace fs = std::filesystem;

// The quiet shoulder is left of the active one. Do not import child buds,
// billow displacements or render-density adjustments into the solve.
void seed(Sim &s, int mode, float time) {
    std::vector<unsigned> roots;
    auto base = generatePoints(&roots);
    auto poses = pose(base, roots, time, false, Motion::Base);
    auto guides = s.buf(4 * 48);
    auto b = (F4 *)guides.contents;
    int n = 0;
    for (int id : {35, 34, 33, 38, 39, 40, 41, 9,  10, 11, 12, 13, 14,
                   15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26}) {
        auto p = poses[id].current;
        b[++n] = F4{1680 + 84 * (p.x - 2), 1680 - 84 * (p.z - 2.7f), 150 + 84 * p.y, 84 * p.w};
    }
    b[0] = F4{float(n), 0, 0, 0};
    s.begin();
    s.run(@"seedBank", V, {s.m, s.a, s.levels, guides}, mode);
    if (mode == 2)
        s.project();
    s.finish();
}
void writeVolume(fs::path path, const float *src, int stride) {
    auto tmp = path.string() + ".partial";
    FILE *f = fopen(tmp.c_str(), "wb");
    if (!f)
        throw std::runtime_error("open output");
    std::vector<float> plane(H);
    for (int k = 0; k < Z; k++) {
        for (int j = 0; j < H; j++)
            plane[j] = std::max(0.f, src[(k * H + j) * stride]);
        if (fwrite(plane.data(), 4, H, f) != H)
            throw std::runtime_error("disk full");
    }
    if (fclose(f))
        throw std::runtime_error("flush failed");
    fs::rename(tmp, path);
}
void report(Sim &s, int t, fs::path folder, bool passive) {
    auto f = std::make_unique<Snapshot>();
    snapshot(s, t, N / 2, *f);
    auto m = (const float *)s.m.contents, a = (const float *)s.a.contents;
    auto b = (const float *)s.b.contents;
    auto l = (const Level *)s.levels.contents;
    int top = 0, margin = N;
    double err = 0, sum = 0, water = 0;
    for (int i = 0; i < V; i++) {
        float q = b[i * 2 + 1] * l[i / H].rho;
        if (!t)
            err = std::max(err, fabs(double(q - m[i * 4 + 3])));
        if (q > .00005f) {
            top = i / H;
            int x = i % N, y = i / N % N;
            margin = std::min({margin, x, N - 1 - x, y, N - 1 - y});
        }
        sum += m[4 * i + 3];
        water += l[i / H].rho * (9. + a[2 * i + 1]);
    }
    if (err > 2e-7)
        throw std::runtime_error("seed saturation mismatch");
    printf("%d %.4f %.4f %.4g %d %.1f %.7g %.9g %.10g\n", t, f->mean, s.w, s.div, 5 * (top + 1),
           margin * 17.5, err, sum, water);
    fflush(stdout);
    if (folder.empty())
        return;
    auto prefix = folder / std::to_string(t);
    capture(folder.c_str(), s, *f);
    if (passive)
        writeVolume(folder.parent_path() / "passive" / (std::to_string(t) + ".lwc"), m + 3, 4);
    FILE *snap = fopen((prefix.string() + ".bin").c_str(), "wb");
    if (!snap || fwrite(f.get(), sizeof *f, 1, snap) != 1)
        throw std::runtime_error("snapshot write");
    fclose(snap);
    // Relative humidity on the same two rows as the saved w and liquid.
    FILE *rh = fopen((prefix.string() + ".rh").c_str(), "wb");
    if (!rh)
        throw std::runtime_error("section write");
    for (int k = 0; k < Z; k++)
        for (int x = 0; x < N; x++) {
            float r = 0;
            for (int j = N / 2; j <= N / 2 + 1; j++) {
                int i = k * H + j * N + x;
                float qt = .009f + a[i * 2 + 1] * .001f, ql = b[2 * i + 1];
                float temp = (289 + a[i * 2]) * l[k].pi + 2433.5f * ql;
                float e = 611.2f * expf(17.67f * (temp - 273.15f) / (temp - 29.65f));
                r += .5f * (qt - ql) * (l[k].p - e) / (.622f * (1 - qt) * e);
            }
            fwrite(&r, 4, 1, rh);
        }
    fclose(rh);
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 4)
            return 2;
        std::string name = argv[1];
        int end = atoi(argv[2]);
        if ((name != "A" && name != "B" && name != "C") || end < 0 || end > 180 || end % 5)
            return 2;
        fs::path root = argv[3], folder = root / name;
        fs::create_directories(folder);
        fs::create_directories(root / "passive");
        Sim s(@"hybrid-all.metal");
        seed(s, 0, 0);
        s.step(1);
        s.check();
        if (s.w > 1e-5)
            throw std::runtime_error("background motion");
        seed(s, name == "C" ? 2 : 1, 0);
        double t = 0;
        for (int goal = 0; goal <= end; goal += 5) {
            @autoreleasepool {
                if (name == "A")
                    seed(s, 1, goal / 180.f);
                else
                    while (t < goal) {
                        @autoreleasepool {
                            float dt = std::min({2.f, .52f / std::max(.01f, s.rate), float(goal - t)});
                            if (dt < .001f && goal - t > .001)
                                throw std::runtime_error("bad dt");
                            s.step(dt);
                            s.check();
                            t += dt;
                        }
                    }
                report(s, goal, folder, name == "C");
            }
        }
    }
}
