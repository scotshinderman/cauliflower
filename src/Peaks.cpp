// Measure connected caps directly in the 3D mask. Sweep down from the
// ceiling one layer at a time, joining all 26-connected occupied cells.
// A lower summit's prominence is the drop to its first connection to a
// higher summit. Keep only peaks in the largest final connected object.
#include <array>
#include <algorithm>
#include <iostream>
#include <fstream>
#include <filesystem>
#include <vector>
#include <stdexcept>
#include <cmath>
namespace fs = std::filesystem;
constexpr int n = 256, plane = n * n, depth = 640;
struct Peak {
    int index, parent;
    unsigned size = 0, cap = 0;
    int drop = 0, higher = -1;
    float top;
};
struct Sweep {
    std::vector<Peak> peaks;
    std::array<int, plane> previous, now;
    std::array<unsigned short, plane> height{};
    int root(int i) {
        while (peaks[i].parent != i) {
            peaks[i].parent = peaks[peaks[i].parent].parent;
            i = peaks[i].parent;
        }
        return i;
    }
    void mask(const std::vector<float> &field, const std::vector<unsigned> &occupied, float cutoff) {
        previous.fill(-1);
        now.fill(-1);
        int z = depth;
        for (auto it = occupied.rbegin(); it != occupied.rend(); ++it) {
            int i = *it;
            if (field[i] < cutoff)
                continue;
            int j = i % plane, x = j % n, y = j / n;
            if (i / plane != z) {
                if (i / plane == z - 1)
                    previous = now;
                else
                    previous.fill(-1);
                now.fill(-1);
                z = i / plane;
            }
            int id = -1;
            auto join = [&](int k) {
                if (k < 0)
                    return;
                k = root(k);
                if (id < 0) {
                    id = k;
                    return;
                }
                if (k == id)
                    return;
                if (peaks[k].top > peaks[id].top)
                    std::swap(id, k);
                auto &p = peaks[k];
                p.drop = 2 * (p.index / plane - z);
                p.higher = id;
                p.cap = p.size;
                p.parent = id;
                peaks[id].size += p.size;
            };
            for (int dy = -1; dy <= 1; ++dy)
                for (int dx = -1; dx <= 1; ++dx) {
                    int cell = ((x + dx) & 255) + n * ((y + dy) & 255);
                    join(previous[cell]);
                    join(now[cell]);
                }
            float top = 2 * z + 1;
            if (i + plane < plane * depth && field[i + plane] < cutoff)
                top += 2 * (field[i] - cutoff) / (field[i] - field[i + plane]);
            if (!height[j])
                height[j] = std::lround(10 * top);
            if (id < 0) {
                id = peaks.size();
                peaks.push_back({i, id, 0, 0, 0, -1, top});
            } else if (top > peaks[id].top) {
                peaks[id].index = i;
                peaks[id].top = top;
            }
            now[j] = id;
            ++peaks[id].size;
        }
    }
    void report(std::ostream &csv, char mode, int s, float q) {
        if (peaks.empty())
            throw std::runtime_error("empty volume");
        int largest = 0;
        for (int i = 0; i < int(peaks.size()); i++)
            if (peaks[i].size > peaks[largest].size)
                largest = i;
        largest = root(largest);
        for (int i = 0; i < int(peaks.size()); i++) {
            auto p = peaks[i];
            if (root(i) != largest || (i != largest && p.drop < 2))
                continue;
            int j = peaks[p.higher < 0 ? i : p.higher].index;
            csv << mode << ',' << s << ',' << q << ',' << 2 * (p.index % n) + 1 << ','
                << 2 * ((p.index / n) % n) + 1 << ',' << p.top << ',' << (i == largest ? -1 : p.drop)
                << ',' << p.cap * 8 << ',' << 2 * (j % n) + 1 << ',' << 2 * ((j / n) % n) + 1 << '\n';
        }
    }
};
int main(int argc, char **argv) {
    if (argc != 5)
        return 2;
    fs::path base = argv[1];
    std::string mode = argv[2];
    fs::create_directories(base / "maps");
    std::vector<float> field(plane * depth);
    std::vector<unsigned> occupied;
    for (int s = std::stoi(argv[3]); s <= std::stoi(argv[4]); ++s) {
        std::string key = mode + std::to_string(s);
        std::ifstream in(base / mode / (std::to_string(s) + ".runs"), std::ios::binary);
        if (!in)
            throw std::runtime_error("missing field");
        occupied.clear();
        std::fill(field.begin(), field.end(), 0.f);
        while (in.peek() != EOF) {
            unsigned h[2];
            __fp16 row[256];
            if (!in.read((char *)h, 8) || h[1] > 256 || size_t(h[0]) + h[1] > field.size() ||
                !in.read((char *)row, 2 * h[1]))
                throw std::runtime_error("bad field");
            for (unsigned j = 0; j < h[1]; ++j) {
                float v = row[j];
                field[h[0] + j] = v;
                if (v >= .25f)
                    occupied.push_back(h[0] + j);
            }
        }
        std::ofstream csv(base / "maps" / (key + ".csv"));
        for (float q : {.25f, .5f, .75f}) {
            Sweep a;
            a.mask(field, occupied, q);
            a.report(csv, mode[0], s, q);
            if (q == .5f) {
                std::ofstream map(base / "maps" / (key + ".u16"), std::ios::binary);
                map.write((char *)a.height.data(), sizeof(a.height));
            }
        }
    }
}
