#include "Fog.hpp"
#include <fstream>
#include <iostream>
// Select one out of eight boundary voxels, with a uniform spatial hash.
int commandSites(int argc, char **argv) {
    if (argc != 3)
        return 1;
    auto g = basic::fog::read(argv[1]);
    auto a = g->getConstAccessor();
    std::ofstream out(argv[2], std::ios::binary);
    int count = 0;
    for (auto it = g->cbeginValueOn(); it; ++it) {
        if (!it.isVoxelValue() || *it < .5f)
            continue;
        auto p = it.getCoord();
        uint32_t h = p.x() * 73856093u ^ p.y() * 19349663u ^ p.z() * 83492791u;
        h ^= h >> 16;
        h *= 0x7feb352du;
        h ^= h >> 15;
        if (h & 7)
            continue;
        bool edge = false;
        for (int j = 0; j < 3; j++) {
            auto q = p;
            q[j]++;
            if (a.getValue(q) < .5f)
                edge = true;
            q[j] -= 2;
            if (a.getValue(q) < .5f)
                edge = true;
        }
        if (!edge)
            continue;
        auto w = g->indexToWorld(p);
        float xyz[3] = {float(w.x()), float(w.y()), float(w.z())};
        out.write((char *)xyz, sizeof(xyz));
        count++;
    }
    std::cout << count << " sites\n";
    return !out || !count;
}
