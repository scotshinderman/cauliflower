#include "Billowy.hpp"
#include "BillowyNoise.hpp"
#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
#include <openvdb/tools/Interpolation.h>

using namespace billowy;
using Vec = openvdb::Vec3d;
using Box = openvdb::tools::BoxSampler;
namespace fs = std::filesystem;
static V vec(Vec p) { return V{float(p.x()), float(p.y()), float(p.z()), 0}; }
static void triple(std::ostream &f, const Vec &p) {
    f << ',' << p.x() << ',' << p.y() << ',' << p.z();
}

int commandFirstPass(int argc, char **argv) {
    try {
        if (argc != 2)
            throw std::runtime_error("Pass the capture directory");
        fs::path dir(argv[1]);
        auto source =
            basic::fog::read(dir.parent_path() / "reference/cloudadjustdensityprofile1.vdb");
        Grid::Ptr surface;
        auto result = firstPass(*source, surface);
        openvdb::io::File out(dir / "native.vdb");
        out.write(openvdb::GridPtrVec{result});
        out.close();
        auto target = basic::fog::read(dir / "houdini.vdb");
        auto e = basic::fog::measure(*target, *result);
        auto baseline = basic::fog::measure(*target, *source);
        std::ofstream(dir / "volume.json")
            << "{\"overlap\":" << e.overlap << ",\"baseline\":" << baseline.overlap
            << ",\"mae\":" << e.mean << "}\n";
        auto density = source->getConstAccessor(), sdf = surface->getConstAccessor();
        auto actual = result->getConstAccessor(), expected = target->getConstAccessor();
        auto size = fs::file_size(dir / "sites.bin") / 12;
        auto load = [&](std::string key, int channels) {
            std::vector<float> values(size * channels);
            std::ifstream f(dir / (key + ".bin"), std::ios::binary);
            if (!f.read((char *)values.data(), values.size() * 4) || f.peek() != EOF)
                throw std::runtime_error("Invalid " + key);
            return values;
        };
        auto sites = load("sites", 3), normal = load("normal", 3), cpt = load("surfaceP", 3);
        auto amount = load("amount", 1), disp = load("disp", 3), advected = load("advected", 3);
        auto prior = load("prior", 1), observed = load("observed", 1),
             check = load("checkvalue", 1);
        std::ofstream csv(dir / "fields.csv");
        csv << "x,y,z,hNx,hNy,hNz,nNx,nNy,nNz,hDx,hDy,hDz,nDx,nDy,nDz,hNoise,nNoise,angle,cptError,"
               "flowError,commonCptNoise,commonFlowNoise,hDensity,nDensity,nativeCheck,"
               "houdiniCheck,vexCheck,normalSwap,noiseSwap,flowSwap\n"
            << std::setprecision(9);
        Displacement noise(false, 0);
        double dx = source->voxelSize()[0];
        for (size_t i = 0; i < size; i++) {
            auto at = [i](const auto &a) { return Vec(a[3 * i], a[3 * i + 1], a[3 * i + 2]); };
            auto ijk = source->transform().worldToIndexCellCentered(at(sites));
            Vec p = ijk.asVec3d(), s = p * .5;
            Vec hn = at(normal), nn = gradient(sdf, s);
            if (!nn.normalize() || hn.length() < .99 || prior[i] != 1)
                throw std::runtime_error("Invalid surface sample");
            Vec nc = source->indexToWorld(p - nn * (Box::sample(sdf, s) / dx));
            Vec hc = at(cpt), ha = at(advected);
            V na = noise.advect(vec(hc));
            float n = noise(vec(nc)), same = noise(vec(hc));
            float flow = std::max(noise.field(vec(ha), 0), noise.field(vec(ha), 10)) - .25f;
            Vec hd = at(disp), nd = -nn * n;
            auto sample = [&](Vec d) { return Box::sample(density, p + d / dx); };
            double angle = std::acos(std::clamp(hn.dot(nn) / hn.length(), -1., 1.)) * 180 / M_PI;
            csv << ijk.x() << ',' << ijk.y() << ',' << ijk.z();
            triple(csv, hn);
            triple(csv, nn);
            triple(csv, hd);
            triple(csv, nd);
            csv << ',' << amount[i] << ',' << n << ',' << angle << ',' << (hc - nc).length() << ','
                << (Vec(na.x, na.y, na.z) - ha).length() << ',' << same << ',' << flow << ','
                << expected.getValue(ijk) << ',' << actual.getValue(ijk) << ',' << sample(nd) << ','
                << sample(hd) << ',' << std::abs(check[i] - observed[i]) << ',' << sample(-hn * n)
                << ',' << sample(-nn * amount[i]) << ',' << sample(-nn * flow) << '\n';
        }
        if (!csv)
            throw std::runtime_error("CSV write failed");
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
    return 0;
}
