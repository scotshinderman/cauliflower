#include "Hero.hpp"
#include <algorithm>
#include <cmath>
#include <iostream>
#include <stdexcept>
#include <string>
#include <openvdb/tree/LeafManager.h>
#include <tbb/parallel_for.h>

namespace hero {
float unit(float x) { return std::clamp(x, 0.f, 1.f); }

void save(Grid::Ptr g, fs::path path) {
    g->setName("density");
    g->tree().prune();
    openvdb::io::File out(path.string());
    out.write(openvdb::GridPtrVec{g});
    out.close();
    std::cout << path.filename() << " " << g->activeVoxelCount() << " voxels\n" << std::flush;
}

void edit(Grid &grid, const std::function<float(Coord, float)> &fn) {
    grid.tree().voxelizeActiveTiles();
    openvdb::tree::LeafManager<Grid::TreeType> leaves(grid.tree());
    leaves.foreach ([&](auto &leaf, size_t) {
        for (auto it = leaf.beginValueOn(); it; ++it) {
            float v = fn(it.getCoord(), *it);
            it.setValue(v);
            if (v == 0)
                it.setValueOff();
        }
    });
}

static float planeNoise(const basic::Mountain &noise, float x, float z, bool base) {
    float offset = base ? 0 : 15, scale = base ? 3 : 5, rough = base ? .55f : .6f;
    F3 p = {x, base ? 0.f : 1.f, z};
    p -= scale * offset;
    float freq = 1 / scale, droop = base ? 8 : 0, w = 1, sum = 0, result = 0, v = 1;
    for (int j = 0; j < 8; j++) {
        F3 q = p * freq;
        q.x -= droop * v;
        v = 2 * noise.scalar({q.x, q.y, q.z}) - .5f;
        result += w * v;
        sum += w;
        w *= rough;
        droop *= rough;
        freq *= 2.01234f;
    }
    v = result / sum;
    return base ? unit(1.5f - 2 * v) : 1 + 3 * std::pow(unit(v), 2.2f);
}

int Planes::index(int x, int z) const { return (x - xmin) * nz + z - zmin; }
float Planes::mask(int x, int y, int z) const { return unit(upper[index(x, z)] - y * dx); }
Planes::Planes(const Grid &grid, const basic::Mountain &noise) {
    auto box = grid.evalActiveVoxelBoundingBox();
    dx = grid.voxelSize()[0];
    if (std::abs(dx - .05f) > 1.e-6 || grid.indexToWorld(openvdb::Vec3d(0)).length() > 1.e-6)
        throw std::runtime_error("Expected the Basic Billowy grid");
    xmin = box.min().x() - 150;
    zmin = box.min().z() - 150;
    nx = box.dim().x() + 300;
    nz = box.dim().z() + 300;
    lower.resize(nx * nz);
    upper.resize(nx * nz);
    tbb::parallel_for(0, nx, [&](int i) {
        for (int j = 0; j < nz; j++) {
            float x = (i + xmin) * dx, z = (j + zmin) * dx;
            lower[i * nz + j] = planeNoise(noise, x, z, true);
            upper[i * nz + j] = planeNoise(noise, x, z, false);
        }
    });
}
// Fold the scalar simplex signal before summing the nine fBm levels.
// The HDA inverts the [-1,5] remap after normalizing the signal.
static float fogNoise(const basic::Mountain &noise, F3 p) {
    constexpr float avg = .497038f, pivot = avg * avg;
    float total = 0, weight = 1, energy = 1;
    p *= .5f;
    for (int i = 0; i <= 8; i++) {
        float v = unit((noise.scalar({p.x, p.y, p.z}) - .15302f) / (.850784f - .15302f));
        total += weight * (std::abs(v - avg) / (1 - avg) - pivot);
        if (i)
            energy += 10 * weight * weight;
        weight *= .5f;
        p *= 2.01234f;
    }
    float d = total / std::sqrt(energy), t = 2 * (d + pivot) - 1;
    return 2 - 6 * unit(d * (1 - .1f * t * t) + pivot);
}
// Process the profile3 density FloatGrid in place. cloudclip1 cuts the floor.
// cloudclip2 splits what remains into lower fog (port 0) and body (port 1).
// Save both before applying Volume Noise Fog to the lower branch only.
void clips(const fs::path &dir, const basic::Mountain &noise, Grid::Ptr source) {
    Planes planes(*source, noise);
    edit(*source, [&](Coord p, float v) {
        return p.y() * planes.dx > planes.lower[planes.index(p.x(), p.z())] ? v : 0.f;
    });
    save(source, dir / "cloudclip1.vdb");
    auto body = source->deepCopy();
    auto upper = [&](Coord p) {
        return p.y() * planes.dx > planes.upper[planes.index(p.x(), p.z())];
    };
    edit(*body, [&](Coord p, float v) { return upper(p) ? v : 0.f; });
    save(body, dir / "body.vdb");
    body.reset();
    edit(*source, [&](Coord p, float v) { return upper(p) ? 0.f : v; });
    save(source, dir / "cloudclip2.vdb");
    edit(*source, [&](Coord p, float v) {
        float mask = planes.mask(p.x(), p.y(), p.z());
        float k = fogNoise(noise, F3{float(p.x()), float(p.y()), float(p.z())} * planes.dx);
        // Blend the input with its noise-scaled value over one world unit
        // below the upper cut. The multiplier can produce signed fog.
        return v + mask * (v * k - v);
    });
    save(source, dir / "volumenoisefog1.vdb");
}
} // namespace hero
int commandHero(int argc, char **argv) {
    using namespace hero;
    try {
        if (argc != 4)
            throw std::runtime_error("Cahokia hero clips|wisps|finish Billowy_dir output_dir");
        fs::path root = argv[2], dir = argv[3];
        fs::create_directories(dir);
        openvdb::initialize();
        std::string mode = argv[1];
        basic::Mountain noise(root.parent_path() / "Mountain/reference");
        if (mode == "clips")
            clips(dir, noise, basic::fog::read(root / "corrected-chain/chain/profile3.vdb"));
        else if (mode == "wisps")
            wisps(dir, noise, billowy::Flow((root / "flow/basis.bin").c_str()));
        else if (mode == "finish")
            finish(dir);
        else
            throw std::runtime_error("Unknown stage");
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
    return 0;
}
