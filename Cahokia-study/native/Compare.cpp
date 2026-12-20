#include "Basic.hpp"
#include <algorithm>
#include <cmath>
#include <iomanip>
#include <sstream>

namespace basic {
// Both particle stages are drawn as actual spheres with a depth test, so
// center movement and radius changes can be evaluated before rasterization.
cloud::Image spheres(const Points &points, bool top) {
    constexpr int w = 800, h = 500;
    cloud::Image out{w, h, {}};
    out.pixels.resize(w * h);
    std::vector<float> depth(w * h, -1e5);
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
            float a = float(y) / h;
            out.pixels[y * w + x] = {.008f + .054f * a, .027f + .06f * a, .134f + .09f * a, 1};
        }
    for (auto p : points) {
        float cx = w / 2 + p.x * 20, cy = top ? 250 + p.z * 20 : 400 - p.y * 20;
        float radius = p.r * 20;
        for (int y = std::max(0, int(cy - radius)); y < std::min(h, int(cy + radius + 1)); y++)
            for (int x = std::max(0, int(cx - radius)); x < std::min(w, int(cx + radius + 1));
                 x++) {
                float a = (x + .5f - cx) / radius, b = (cy - y - .5f) / radius;
                float d = 1 - a * a - b * b;
                if (d < 0)
                    continue;
                float c = std::sqrt(d), z = (top ? p.y : p.z) + c * p.r;
                int idx = y * w + x;
                if (z < depth[idx])
                    continue;
                depth[idx] = z;
                float light = .315f * std::max(0.f, -.48f * a + .76f * b + .44f * c);
                out.pixels[idx] = {.068f + light, .093f + light, .17f + .87f * light, 1};
            }
    }
    return out;
}
static std::string describe(const Points &pts) {
    float r = 0, y = 0;
    for (auto p : pts) {
        r += p.r;
        y = std::max(y, p.y + p.r);
    }
    std::ostringstream o;
    o << pts.size() << " spheres    mean radius " << std::fixed << std::setprecision(2)
      << r / pts.size() << "    top " << y;
    return o.str();
}
Pair compare(int stage, bool isolate, bool top, Parameters settings, const std::string &dir,
             cloud::Renderer &gpu) {
    auto reference =
        readPoints(dir + (stage == 0 ? "/cloudshapegenerate1.points" : "/mountain1.points"));
    auto native = generate(settings);
    if (stage == 1 && isolate)
        native = readPoints(dir + "/cloudshapegenerate1.points");
    if (stage > 0)
        native = mountain(std::move(native), settings);
    if (stage == 2) {
        if (isolate)
            native = reference;
        return compareFog(native, dir + "/reference.vdb", settings.radiusScale, top, gpu);
    }
    auto stats = describe(reference) + "     |     " + describe(native);
    if (stage == 1 && isolate) {
        // Correspondence exists only with the same ordered input points.
        double sum = 0;
        for (size_t i = 0; i < reference.size(); i++) {
            auto a = reference.at(i), b = native.at(i);
            double dx = a.x - b.x, dz = a.z - b.z;
            sum += dx * dx + dz * dz;
        }
        std::ostringstream out;
        out << reference.size() << " corresponding points    /    horizontal RMS position error "
            << std::fixed << std::setprecision(3) << std::sqrt(sum / reference.size())
            << " scene units";
        stats = out.str();
    }
    return {spheres(reference, top), spheres(native, top), stats};
}
} // namespace basic
