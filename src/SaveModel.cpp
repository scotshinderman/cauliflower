#include "Volume.hpp"
#include <openvdb/openvdb.h>

void saveModel(const Volume &v,const char *path) {
    openvdb::initialize();
    auto grid=openvdb::FloatGrid::create(0.f);
    grid->setName("density");
    grid->setGridClass(openvdb::GRID_FOG_VOLUME);
    auto xform=openvdb::math::Transform::createLinearTransform(v.spacing[0]);
    xform->postTranslate(openvdb::Vec3d(v.corner[0]+.5*v.spacing[0],
        v.corner[1]+.5*v.spacing[1],v.corner[2]+.5*v.spacing[2]));
    grid->setTransform(xform);
    auto access=grid->getAccessor();
    size_t i=0;
    for(unsigned z=0;z<v.n[2];++z)
        for(unsigned y=0;y<v.n[1];++y)
            for(unsigned x=0;x<v.n[0];++x,++i)
                if(v.density[i]>0) access.setValue(openvdb::Coord(x,y,z),v.density[i]);
    openvdb::io::File file(path);
    file.write(openvdb::GridPtrVec{grid});
    file.close();
}
