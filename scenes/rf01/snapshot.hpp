#pragma once
#include <cstring>
#include <vector>
// On-disk float32 format. Time in seconds, LWP statistics in g/m²,
// peak |w| in m/s. section pairs are (w, ql) with ql in g/kg.
// Keep the layout stable for recordings saved before the live viewer.
template <int Width> struct Frame {
    float t, mean, sd, peak;
    int row;
    float path[Width * Width], section[300 * Width * 2];
};
static_assert(sizeof(Frame<96>) == 267284);
static_assert(sizeof(Frame<192>) == 608276);

// The same data for a grid chosen at run time.
struct Snapshot {
    float t, mean, sd, peak;
    int row;
    std::vector<float> path, section;
    explicit Snapshot(int width)
        : t(0), mean(0), sd(0), peak(0), row(0), path(width * width), section(300 * width * 2) {}
    std::vector<char> bytes() const {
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
};
