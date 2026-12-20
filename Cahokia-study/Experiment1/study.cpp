#include "Volume.hpp"
#include "Mask.hpp"
#include <openvdb/openvdb.h>
#include <openvdb/tools/Interpolation.h>
#include <tbb/parallel_for.h>
#include <fstream>
#include <iostream>
struct Part {
    std::string name;
    double u,v,w,rx,ry,rz,x,y,z,sx,sy,sz,angle,fade;
};
int main(int argc,char**argv) {
    if(argc!=5 && argc!=6) return 2;
    double strength=argc==6?std::stod(argv[5]):0.;
    if(!(strength>=0 && strength<=1))return 2;
    openvdb::initialize();
    openvdb::io::File file(argv[1]); file.open();
    auto g=openvdb::gridPtrCast<openvdb::FloatGrid>(file.readGrid("density"));
    double h=1/g->voxelSize()[0];
    std::ifstream recipe(argv[2]); double d=atof(argv[3]);
    Volume a{};
    for(int i=0;i<3;i++){
        double len;
        if(!(recipe>>a.corner[i]>>len)) return 1;
        a.n[i]=ceil(len/d); a.spacing[i]=d;
    }
    auto [nx,ny,nz]=a.n;
    a.density.resize(size_t(nx)*ny*nz);
    Part p;
    while(recipe>>p.name>>p.u>>p.v>>p.w>>p.rx>>p.ry>>p.rz>>p.x>>p.y>>p.z>>p.sx>>p.sy>>p.sz>>p.angle>>p.fade){
        std::cerr<<p.name<<" ";
        double c=cos(p.angle*M_PI/180),s=sin(p.angle*M_PI/180);
        const double radius=std::min({p.rx*abs(p.sx),p.ry*abs(p.sy),p.rz*abs(p.sz)});
        const double reach=std::min(.21,12./radius)*strength;
        const double limit=1+.65*reach;
        // World frame is image right, up, toward camera. Disney uses -Z, Y, X.
        tbb::parallel_for(0,int(nz),[&](int k){
            auto acc=g->getConstAccessor();
            double z=(a.corner[2]+(k+.5)*d-p.z)/p.sz;
            if(abs(z)>limit*p.rz) return;
            for(int j=0;j<ny;j++){
                double y=a.corner[1]+(j+.5)*d-p.y;
                if(abs(y)>limit*(abs(c*p.ry*p.sy)+abs(s*p.rx*p.sx)))continue;
                for(int i=0;i<nx;i++){
                    double x=a.corner[0]+(i+.5)*d-p.x;
                    double u=(x*c+y*s)/p.sx,v=(y*c-x*s)/p.sy;
                    double r=u*u/(p.rx*p.rx)+v*v/(p.ry*p.ry)+z*z/(p.rz*p.rz);
                    if(r>=limit*limit)continue;
                    double Y=p.v+v;
                    if(p.name=="west" || p.name=="balcony" || p.name=="step" || p.name=="flank"){
                        double below=std::max(0.,-v-29);
                        Y-=below*below*.003;
                    }
                    auto q=openvdb::Vec3d(p.w+z,Y,-p.u-u)*h;
                    float b=openvdb::tools::BoxSampler::sample(acc,q);
                    if(b<=0) continue;
                    double depth=1-sqrt(r);
                    if(strength>0 && depth<p.fade+reach){
                        // The crop envelope is a soft guide. Suppress displacement
                        // at naturally tenuous edges and inside the solid core.
                        float mask=cut::ramp(b*5)*cut::ramp((p.fade+reach-depth)/p.fade);
                        depth+=reach*mask*cut::shift(x,y,z*p.sz,std::clamp(radius*.47,16.,36.));
                    }
                    double t=std::clamp(depth/p.fade,0.,1.);
                    auto &out=a.density[(k*ny+j)*nx+i];
                    out=std::max(out,float(b*t*t*(3-2*t)));
                }
            }
        });
    }
    if(!recipe.eof())return 1;
    g.reset();file.close();render(a,argv[4]);
}
