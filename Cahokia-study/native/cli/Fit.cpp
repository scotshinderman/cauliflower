// Optional offline preset selection. No captured particles enter the native
// generator. Compare coarse silhouettes in two projections before and after
// Mountain to find a useful random seed for the specific reference.
#include "Basic.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <iostream>
using namespace basic;
using Silhouette = std::array<bool, 160 * 100 * 2>;
static Silhouette draw(const Points &pts) {
    Silhouette bits{};
    for (auto p : pts)
        for (int top : {0, 1}) {
            float u = p.x * 4 + 80, v = top ? p.z * 4 + 50 : p.y * 4 + 10, r = p.r * 4;
            for (int y = std::max(0, int(v - r)); y <= std::min(99, int(v + r)); y++) {
                float s = r * r - (y - v) * (y - v);
                if (s < 0)
                    continue;
                int a = std::max(0, int(std::ceil(u - std::sqrt(s)))),
                    b = std::min(159, int(u + std::sqrt(s)));
                if (b >= a)
                    std::fill_n(bits.begin() + 16000 * top + y * 160 + a, b - a + 1, true);
            }
        }
    return bits;
}
static double distance(const Silhouette &a, const Silhouette &b) {
    int n = 0;
    for (int i = 0; i < 32000; i++)
        n += (a[i] != b[i]) * (i >= 16000 ? 1 : 2);
    return n;
}
int commandFit(int argc, char **argv) {
    if (argc != 2)
        return 2;
    std::string path = argv[1];
    auto a = draw(readPoints(path + "/cloudshapegenerate1.points"));
    auto b = draw(readPoints(path + "/mountain1.points"));
    double best = 1e10;
    for (int i = 1; i <= 20000; i++) {
        Parameters s;
        s.seed = i;
        auto pts = generate(s);
        if (std::abs(int(pts.size()) - 407) > 42)
            continue;
        double cost = distance(a, draw(pts)) + distance(b, draw(mountain(pts, s))) +
                      6 * std::abs(int(pts.size()) - 407);
        if (cost < best) {
            best = cost;
            std::cout << i << " " << pts.size() << " " << cost << std::endl;
        }
    }
    return 0;
}
