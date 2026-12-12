#include "Volume.hpp"
#include <openvdb/openvdb.h>
#include <cmath>
#include <stdexcept>

Volume loadVolume(const char *path) {
    openvdb::initialize();
    openvdb::io::File file(path);
    file.open();
    auto meta = file.readGridMetadata("density");
    if (!meta->isType<openvdb::FloatGrid>()) throw std::runtime_error("expected float density");
    // Inspect file metadata before materializing even the sparse tree.
    auto lo = meta->metaValue<openvdb::Vec3i>("file_bbox_min");
    auto hi = meta->metaValue<openvdb::Vec3i>("file_bbox_max");
    Volume v{};
    size_t count=1;
    auto &xf=meta->transform();
    if (!xf.isLinear()) throw std::runtime_error("nonlinear transform unsupported");
    auto origin=xf.indexToWorld(openvdb::Vec3d(0));
    auto corner=xf.indexToWorld(openvdb::Vec3d(lo.x()-.5,lo.y()-.5,lo.z()-.5));
    for (int a=0;a<3;++a) {
        openvdb::Vec3d unit(0); unit[a]=1;
        auto step=xf.indexToWorld(unit)-origin;
        if (step[a]<=0 || step[(a+1)%3]!=0 || step[(a+2)%3]!=0)
            throw std::runtime_error("expected positive axis-aligned grid transform");
        auto extent=int64_t(hi[a])-lo[a]+1;
        if (extent<=0 || extent>2048 || count>(512ull<<20)/sizeof(float)/extent)
            throw std::runtime_error("dense preview budget exceeded; select a reduced VDB");
        v.n[a]=extent; v.spacing[a]=step[a]; v.corner[a]=corner[a]; count*=extent;
    }
    auto grid=openvdb::gridPtrCast<openvdb::FloatGrid>(file.readGrid("density"));
    if (grid->background()!=0) throw std::runtime_error("expected vacuum background");
    v.density.reserve(count);
    auto access=grid->getConstAccessor();
    for(unsigned k=0;k<v.n[2];++k) for(unsigned j=0;j<v.n[1];++j) for(unsigned i=0;i<v.n[0];++i) {
        float d=access.getValue(openvdb::Coord(lo.x()+int(i),lo.y()+int(j),lo.z()+int(k)));
        if (!(d>=0) || !std::isfinite(d)) throw std::runtime_error("invalid density");
        v.density.push_back(d);
    }
    return v;
}
