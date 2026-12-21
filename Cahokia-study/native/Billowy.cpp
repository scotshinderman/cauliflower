#include "Billowy.hpp"
#ifdef CAHOKIA_NODE_METAL
#include "NodeCompute.hpp"
#endif
#include "BillowyNoise.hpp"
#include <iostream>
#include <openvdb/tools/FastSweeping.h>
#include <openvdb/tools/GridTransformer.h>
#include <openvdb/tools/Morphology.h>
#include <openvdb/tree/LeafManager.h>

namespace billowy {
using namespace openvdb;
using Box = tools::BoxSampler;

// The large lobes use a two-voxel surface grid. The density being
// displaced always stays at the original resolution and transform.
static Grid::Ptr distanceField(const Grid &active, bool detail) {
    if (detail)
        return tools::fogToSdf(active, .5f);
    auto coarse = Grid::create();
    auto transform = active.transform().copy();
    transform->preScale(2.);
    coarse->setTransform(transform);
    tools::resampleToMatch<tools::PointSampler>(active, *coarse);
    return tools::fogToSdf(*coarse, .5f);
}

// The field on pass k weights displacement on pass k+1. The final
// pass needs density only, so avoid allocating another auxiliary tree.
static Grid::Ptr makeHistory(const Grid &active, bool needed) {
    auto result = Grid::create(1.f);
    if (needed) {
        result->setTransform(active.transform().copy());
        result->tree().topologyUnion(active.tree());
        result->tree().voxelizeActiveTiles();
    }
    return result;
}

Vec3d gradient(const Grid::ConstAccessor &dist, const Vec3d &p) {
    Vec3d n;
    for (int axis = 0; axis < 3; axis++) {
        Vec3d h(0);
        h[axis] = 1;
        n[axis] = Box::sample(dist, p + h) - Box::sample(dist, p - h);
    }
    return n;
}

// Cloud Billowy Noise. Read a fog FloatGrid and return displaced density on
// its original lattice. cloudbillowynoise2 rebuilds normals for four passes,
// carrying a scalar weight per voxel. cloudbillowynoise3 adds detail once.
// A non-null surface requests the single-pass diagnostic and receives its SDF.
static Grid::Ptr execute(const Grid &input, bool detail, Grid::Ptr *surface) {
    Grid::Ptr current, history;
    const float dx = input.voxelSize()[0];
    const int passes = (detail || surface) ? 1 : 4;
    for (int k = 0; k < passes; k++) {
        const Grid &source = current ? *current : input;
        Displacement noise(detail, k);
        auto next = source.deepCopy();
        // Allow room for outward displacement. The HIP estimates this
        // by scattering probes. Use a conservative bound on the noise.
        float reach = noise.amplitude * (detail ? .6f : .75f);
        int width = int(std::ceil(reach / dx)) + 2;
        tools::dilateActiveValues(next->tree(), width, tools::NN_FACE_EDGE_VERTEX,
                                  tools::EXPAND_TILES);
        next->tree().voxelizeActiveTiles();
        auto sdf = distanceField(*next, detail);
        if (surface)
            *surface = sdf;
        auto memory = makeHistory(*next, k + 1 < passes);
#ifdef CAHOKIA_NODE_METAL
        if (nodegpu::enabled()) {
            nodegpu::billow(source, *sdf, history.get(), *next, *memory, k, detail);
        } else
#endif
        {
            openvdb::tree::LeafManager<Grid::TreeType> leaves(next->tree());
            leaves.foreach ([&](auto &leaf, size_t) {
                auto density = source.getConstAccessor(), dist = sdf->getConstAccessor();
                auto prior = (history ? *history : source).getConstAccessor();
                auto *saved = memory->tree().probeLeaf(leaf.origin());
                for (auto it = leaf.beginValueOn(); it; ++it) {
                    auto coord = it.getCoord();
                    Vec3d p = coord.asVec3d();
                    Vec3d s = p * (detail ? 1. : .5);
                    float d = Box::sample(dist, s);
                    float value = *it;
                    if (std::abs(d) <= reach + 3 * dx || value > 0) {
                        Vec3d normal = gradient(dist, s);
                        // Closest point and displacement use index units here.
                        // Only the noise coordinates are converted to world space.
                        if (normal.normalize() && std::isfinite(d) && std::abs(d) < 1000) {
                            Vec3d cpt = p - normal * (d / dx);
                            Vec3d w = source.indexToWorld(cpt);
                            float prev = history ? Box::sample(prior, cpt) : 1.f;
                            float amount = noise(V{float(w.x()), float(w.y()), float(w.z()), 0}) * prev;
                            // Pull density from behind the surface for positive amounts.
                            // The signed noise is dimensionless. Amplitude is in scene units.
                            value = Box::sample(density, p - normal * (amount * noise.amplitude / dx));
                            if (saved)
                                saved->setValueOnly(it.pos(), (amount + prev) * .5f);
                        }
                    }
                    it.setValue(value);
                    if (value == 0)
                        it.setValueOff();
                }
            });
        }
        next->tree().prune();
        current = std::move(next);
        history = std::move(memory);
        std::cerr << "Pass " << k + 1 << "  " << current->activeVoxelCount() << " active voxels\n";
    }
    return current;
}

Grid::Ptr displace(const Grid &input, bool detail) { return execute(input, detail, nullptr); }
Grid::Ptr firstPass(const Grid &input, Grid::Ptr &surface) {
    return execute(input, false, &surface);
}
} // namespace billowy
