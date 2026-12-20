#include "Cloud.hpp"
#include <cmath>
#include <fstream>
#include <set>
#include <stdexcept>

namespace cloud {
void validate(const Recipe &r) {
    if (!(r.mask >= 0 && r.mask <= 1) || r.frame < 0 || r.frame > 144 || r.parts.empty())
        throw std::runtime_error("Invalid mask, frame or empty assembly");
    std::set<std::string> names;
    for (auto &p : r.parts) {
        if (p.name.empty() || !names.insert(p.name).second)
            throw std::runtime_error("Each piece needs a unique name");
        for (double n :
             {p.u, p.v, p.w, p.rx, p.ry, p.rz, p.x, p.y, p.z, p.sx, p.sy, p.sz, p.angle, p.fade})
            if (!std::isfinite(n) || std::abs(n) > 10000)
                throw std::runtime_error("Invalid value on " + p.name);
        if (p.rx <= 0 || p.ry <= 0 || p.rz <= 0 || std::abs(p.sx) < .01 || std::abs(p.sy) < .01 ||
            std::abs(p.sz) < .01 || p.fade <= 0 || p.fade > 1)
            throw std::runtime_error("Invalid radii, scale or feather on " + p.name);
    }
}
// Import the existing text recipe. The motion field is authored in this domain.
Recipe readAssembly(const std::string &path) {
    std::ifstream f(path);
    for (int expected : {-192, 384, -120, 240, -173, 345}) {
        int value;
        if (!(f >> value) || value != expected)
            throw std::runtime_error("Invalid Cahokia bounds in " + path);
    }
    Recipe r;
    Part p;
    while (f >> p.name) {
        if (!(f >> p.u >> p.v >> p.w >> p.rx >> p.ry >> p.rz >> p.x >> p.y >> p.z >> p.sx >> p.sy >>
              p.sz >> p.angle >> p.fade))
            throw std::runtime_error("Incomplete part " + p.name);
        r.parts.push_back(p);
    }
    validate(r);
    return r;
}
} // namespace cloud
