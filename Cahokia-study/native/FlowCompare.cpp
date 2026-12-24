#include "BillowyNoise.hpp"
#include "Flow.hpp"
#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
namespace fs = std::filesystem;
using namespace billowy;

struct Error {
    double square = 0, peak = 0;
    size_t count = 0;
    void add(F3 v) {
        double d = simd_length(v);
        if (!std::isfinite(d))
            throw std::runtime_error("Nonfinite vector");
        square += d * d;
        peak = std::max(peak, d);
        count++;
    }
    double rms() const { return std::sqrt(square / count); }
};
struct Row {
    Error strength, term, prefix, vop, tail;
};
bool compare(const Flow &flow, const fs::path &dir, std::string name) {
    auto file = dir / (name + ".bin");
    size_t n = fs::file_size(file) / (22 * 12);
    std::vector<float> buf(22 * n * 3);
    std::ifstream in(file, std::ios::binary);
    if (!n || !in.read(reinterpret_cast<char *>(buf.data()), buf.size() * 4) || in.peek() != EOF)
        throw std::runtime_error("Invalid flow probes");
    Row rows[7];
    Error old;
    Displacement baseline(false, 0);
    std::ofstream vectors(dir / (name + "-vectors.bin"), std::ios::binary);
    for (size_t i = 0; i < n; i++) {
        auto ref = [&](int field) {
            auto v = buf.data() + 3 * (field * n + i);
            return F3{v[0], v[1], v[2]};
        };
        F3 p = ref(0);
        auto original = baseline.legacyAdvect({p.x, p.y, p.z, 0});
        old.add(original.xyz - p - ref(18));
        FlowStep steps[Flow::octaves];
        flow.displacement(p, 1.82801f, 1, steps);
        for (int j = 0; j < Flow::octaves; j++) {
            auto [term, total] = steps[j];
            auto &row = rows[j];
            row.strength.add(ref(3 * j + 1));
            row.term.add(term - ref(3 * j + 1));
            row.prefix.add(total - ref(3 * j + 2));
            if (j) {
                rows[j - 1].vop.add(total - ref(3 * j));
                rows[j - 1].tail.add(ref(3 * j) - ref(3 * j - 1));
            }
            vectors.write(reinterpret_cast<const char *>(&term), 12);
            vectors.write(reinterpret_cast<const char *>(&total), 12);
        }
    }
    vectors.close();
    if (!vectors)
        throw std::runtime_error("Vector write failed");
    bool ok = true;
    for (int j = 0; j < 7; j++) {
        auto &r = rows[j];
        std::cout << name << ',' << j + 1 << ',' << n << ',' << r.strength.rms() << ','
                  << r.term.rms() << ',' << r.term.peak << ',' << r.prefix.rms() << ','
                  << r.prefix.peak << ',';
        if (j < 6)
            std::cout << r.vop.rms() << ',' << r.vop.peak << ',' << r.tail.rms();
        else
            std::cout << ",,";
        std::cout << ',';
        if (j == 5)
            std::cout << old.rms();
        std::cout << '\n';
        ok &= r.term.rms() < 1e-6 && r.prefix.rms() < 1e-6 && (j == 6 || r.vop.rms() < 1e-6);
    }
    return ok;
}
// Optional downstream check at fixed Houdini closest points. The reference
// amount was recovered from the volume feedback and checked by resampling.
bool combined(const Flow &flow, const fs::path &dir, const char *xnoise) {
    XNoise4 basis(xnoise);
    Displacement field(false, 0);
    field.basis = &basis;
    field.flow = &flow;
    auto first = dir.parent_path() / "first-pass";
    std::ifstream pt(first / "surfaceP.bin", std::ios::binary);
    std::ifstream adv(first / "advected.bin", std::ios::binary);
    std::ifstream amount(first / "amount.bin", std::ios::binary);
    Error position, matched, legacy, shared;
    auto scalar = [&](V p) { return std::max(field.field(p, 0), field.field(p, 10)) - .25f; };
    V p = {}, h = {};
    float ref;
    while (pt.read(reinterpret_cast<char *>(&p), 12)) {
        if (!adv.read(reinterpret_cast<char *>(&h), 12) ||
            !amount.read(reinterpret_cast<char *>(&ref), 4))
            throw std::runtime_error("Incomplete first-pass probes");
        position.add(field.advect(p).xyz - h.xyz);
        matched.add({field(p) - ref, 0, 0});
        legacy.add({scalar(field.legacyAdvect(p)) - ref, 0, 0});
        shared.add({scalar(h) - ref, 0, 0});
    }
    if (!position.count || pt.gcount() || adv.peek() != EOF || amount.peek() != EOF)
        throw std::runtime_error("Mismatched first-pass probes");
    std::ofstream out(dir / "combined.csv");
    out << "count,position_rms,legacy_amount_rms,native_amount_rms,shared_position_amount_rms,"
           "amount_max\n"
        << std::setprecision(10) << position.count << ',' << position.rms() << ',' << legacy.rms()
        << ',' << matched.rms() << ',' << shared.rms() << ',' << matched.peak << '\n';
    out.close();
    return out && position.rms() < 2e-6 && matched.rms() < 1e-5;
}
int commandFlow(int argc, char **argv) {
    try {
        if (argc != 2 && argc != 3)
            throw std::runtime_error("Cahokia flow capture_dir [xnoise_basis]");
        fs::path dir = argv[1];
        Flow flow((dir / "basis.bin").c_str());
        std::cout << std::setprecision(9)
                  << "dataset,octave,count,term_size,term_error,term_max,prefix_error,prefix_max,"
                     "vop_error,vop_max,tail_size,old_error\n";
        bool ok = compare(flow, dir, "surface");
        ok &= compare(flow, dir, "validation");
        if (argc == 3)
            ok &= combined(flow, dir, argv[2]);
        return ok ? 0 : 1;
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
}
