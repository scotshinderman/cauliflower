#include "Billowy.hpp"
#include <algorithm>
#include <openvdb/tools/MeshToVolume.h>
#include <openvdb/tools/VolumeToMesh.h>
#include <openvdb/tree/LeafManager.h>

namespace billowy {
// cloudclip5 in Basic Billowy. Input is scalar particle fog without a mask.
// Keep the positive side of the horizontal plane at world Y=0.4. There is
// no edge ramp or noise. Voxel centers on this plane are discarded too.
void clip5(Grid &fog) {
    fog.tree().voxelizeActiveTiles();
    openvdb::tree::LeafManager<Grid::TreeType> leaves(fog.tree());
    leaves.foreach ([&](auto &leaf, size_t) {
        for (auto it = leaf.beginValueOn(); it; ++it) {
            if (float(fog.indexToWorld(it.getCoord()).y()) <= .4f) {
                it.setValue(0.f);
                it.setValueOff();
            }
        }
    });
    fog.tree().prune();
}

// Cloud Adjust Density Profile. Input and result are separate fog FloatGrids
// on the same lattice. Blend from 0.5 in the interior using signed distance to
// the 0.1 contour. profile1 sets a unit rim, profile3 keeps the incoming rim.
// The mesh and signed distance field are temporary, never output density.
Grid::Ptr profile(const Grid &fog, bool finalPass) {
    // The input is fog, so the converter uses the explicit 0.1 isovalue. Rebuild on
    // the original transform, including the one-voxel exterior shell.
    std::vector<openvdb::Vec3s> vertices;
    std::vector<openvdb::Vec3I> triangles;
    std::vector<openvdb::Vec4I> quads;
    openvdb::tools::volumeToMesh(fog, vertices, triangles, quads, .1);
    if (vertices.empty())
        throw std::runtime_error("No density surface at 0.1");
    const float thickness = finalPass ? 1.f : .5f;
    auto surface = openvdb::tools::meshToSignedDistanceField<Grid>(
        fog.transform(), vertices, triangles, quads, 1.f,
        float(thickness / fog.voxelSize()[0] + 5));
    auto out = fog.deepCopy();
    out->tree().topologyUnion(surface->tree());
    out->tree().voxelizeActiveTiles();
    openvdb::tree::LeafManager<Grid::TreeType> leaves(out->tree());
    leaves.foreach ([&](auto &leaf, size_t) {
        auto sdf = surface->getConstAccessor();
        for (auto it = leaf.beginValueOn(); it; ++it) {
            float dist = sdf.getValue(it.getCoord());
            float t = std::clamp((dist + thickness) / (.5f * thickness), 0.f, 1.f);
            // In the second profile, retain the displaced outer fog unchanged.
            float rim = finalPass ? *it : 1.f;
            it.setValue(.5f + t * (rim - .5f));
        }
    });
    out->tree().prune();
    return out;
}
} // namespace billowy
