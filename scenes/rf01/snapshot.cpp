#include "snapshot.hpp"
#include <vector>

Snapshot::Snapshot(int width)
    : t(0), mean(0), sd(0), peak(0), row(0), path(width * width), section(300 * width * 2) {}

std::vector<char> Snapshot::bytes() const {
    std::vector<char> out;
    auto add = [&](const void *data, size_t size) {
        out.insert(out.end(), (const char *)data, (const char *)data + size);
    };
    for (float value : {t, mean, sd, peak})
        add(&value, sizeof value);
    add(&row, sizeof row);
    add(path.data(), path.size() * sizeof(float));
    add(section.data(), section.size() * sizeof(float));
    return out;
}
