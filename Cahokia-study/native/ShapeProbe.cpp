// Diagnostic only. capture_shape.py supplies primitive samples on stdin.
#include "ShapeGeometry.hpp"
#include <cmath>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

namespace shape {
// Sampler for shape_replay.py. Requests contain a stage name and count,
// plus XYZ for spatial queries. Replies supply scalar or vector samples
// and ordered scatter streams. generate() writes the same XYZR format as shape-generate.
struct Probe : Sampler {
    bool emit(const Stream &a, size_t) override { return a.gate < .2f; }
    float number() {
        float f;
        if (!(std::cin >> f) || !std::isfinite(f))
            throw std::runtime_error("Invalid calibration stream");
        return f;
    }
    V triple() { return {number(), number(), number()}; }
    void query(const std::string &key, const Cloud &a) {
        std::cout << key << " " << a.size() << "\n";
        for (auto &q : a)
            std::cout << q.p.x << " " << q.p.y << " " << q.p.z << "\n";
        std::cout.flush();
    }
    std::vector<Stream> samples(int k, size_t count) override {
        std::cout << "stream" << k << " " << count << std::endl;
        std::vector<Stream> result(count);
        std::vector<bool> used(count);
        for (auto &a : result) {
            if (!(std::cin >> a.rank) || a.rank >= count || used[a.rank])
                throw std::runtime_error("Invalid permutation");
            used[a.rank] = true;
            a.gate = number();
            for (auto &v : a.u)
                v = triple();
        }
        return result;
    }

    void distort(Cloud &a) override {
        query("perlin", a);
        for (auto &q : a)
            q.p = q.p + triple();
    }
    void primary(Cloud &a) override {
        query("scloud", a);
        for (auto &q : a)
            q.r = .1f * number();
    }
    void secondary(int k, Cloud &a) override {
        query("simplex" + std::to_string(k + 1), a);
        for (auto &q : a)
            q.r *= .75f + .5f * number();
    }
};
} // namespace shape
int commandShapeProbe(int argc, char **argv) {
    try {
        if (argc != 3)
            throw std::runtime_error("Expected output directory and lift");
        shape::Probe probe;
        shape::Settings cfg;
        cfg.lift = std::stof(argv[2]);
        std::cout << std::setprecision(9);
        shape::generate(cfg, probe, argv[1]);
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
    return 0;
}
