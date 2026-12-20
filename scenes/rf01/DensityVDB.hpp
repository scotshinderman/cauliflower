#pragma once
#include <memory>
#include <vector>
namespace density {
struct Frame {
    Frame(int width, int seconds, int index, bool bomex = false);
    ~Frame();
    void scalar(const char *name, const char *units, const float *v);
    void velocity(const float *u, const float *v, const float *w);
    void save(const char *path) const;

  private:
    struct Impl;
    std::unique_ptr<Impl> impl;
};
struct Info {
    int width, seconds, index;
    bool liquid, bomex;
};
Info inspect(const char *path);
int width(const char *path);
void write(const char *path, int n, const float *values);
std::vector<float> read(const char *path, const char *name = "density");
// Unpack one component on RF01's positive faces for comparisons to the raw solver.
std::vector<float> readVelocity(const char *path, int axis);
} // namespace density
