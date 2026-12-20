#include "DensityVDB.hpp"
#include <openvdb/openvdb.h>
#include <filesystem>
#include <stdexcept>

namespace density {
namespace fs = std::filesystem;
namespace vdb = openvdb;
struct Frame::Impl {
    int n, seconds, index;
    bool bomex;
    vdb::GridPtrVec grids;
    void add(vdb::GridBase::Ptr grid, const char *name, const char *units) {
        grid->setName(name);
        grid->insertMeta("units", vdb::StringMetadata(units));
        grid->insertMeta("rf01_width", vdb::Int32Metadata(n));
        grid->insertMeta("rf01_levels", vdb::Int32Metadata(300));
        if (seconds >= 0)
            grid->insertMeta("rf01_seconds", vdb::Int32Metadata(seconds));
        if (index >= 0)
            grid->insertMeta("rf01_frame", vdb::Int32Metadata(index));
        grid->insertMeta("atmosphere", vdb::StringMetadata(bomex ? "BOMEX" : "RF01"));
        double d = (bomex ? 6400. : 3360.) / n, dz = bomex ? 10. : 5.;
        auto transform = vdb::math::Transform::createLinearTransform();
        transform->postScale(vdb::Vec3d(d, d, dz));
        transform->postTranslate(vdb::Vec3d(.5 * d, .5 * d, .5 * dz));
        grid->setTransform(transform);
        grids.push_back(grid);
    }
};
Frame::Frame(int n, int seconds, int index, bool bomex) : impl(new Impl{n, seconds, index, bomex, {}}) { vdb::initialize(); }
Frame::~Frame() = default;
void Frame::scalar(const char *name, const char *units, const float *values) {
    int n = impl->n;
    auto grid = vdb::FloatGrid::create(0.f);
    if (std::string(name) == "density")
        grid->setGridClass(vdb::GRID_FOG_VOLUME);
    impl->add(grid, name, units);
    auto access = grid->getAccessor();
    for (int z = 0; z < 300; z++)
        for (int y = 0; y < n; y++)
            for (int x = 0; x < n; x++) {
                float v = *values++;
                if (v != 0.f)
                    access.setValue(vdb::Coord(x, y, z), v);
            }
}
void Frame::velocity(const float *u, const float *v, const float *w) {
    auto grid = vdb::Vec3SGrid::create(vdb::Vec3s(0));
    grid->setGridClass(vdb::GRID_STAGGERED);
    grid->setVectorType(vdb::VEC_CONTRAVARIANT_RELATIVE);
    grid->setIsInWorldSpace(true);
    impl->add(grid, "vel", "m/s");
    auto access = grid->getAccessor();
    const int n = impl->n, plane = n * n;
    // OpenVDB MAC components sit half a voxel below their index. RF01
    // components sit half a voxel above it. Include both periodic seam
    // faces and the top lid so the last layer also samples correctly.
    for (int z = 0; z < 300; z++)
        for (int y = 0; y < n; y++) {
            int row = z * plane + y * n;
            for (int x = 0; x < n; x++) {
                int i = row + x;
                vdb::Vec3s value(u[x ? i - 1 : row + n - 1], v[y ? i - n : i + plane - n],
                                 z ? w[i - plane] : 0.f);
                if (value != vdb::Vec3s(0))
                    access.setValue(vdb::Coord(x, y, z), value);
                if (!y && v[i + plane - n] != 0.f)
                    access.setValue(vdb::Coord(x, n, z), vdb::Vec3s(0, v[i + plane - n], 0));
                if (z == 299 && w[i] != 0.f)
                    access.setValue(vdb::Coord(x, y, 300), vdb::Vec3s(0, 0, w[i]));
            }
            if (u[row + n - 1] != 0.f)
                access.setValue(vdb::Coord(n, y, z), vdb::Vec3s(u[row + n - 1], 0, 0));
        }
}
void write(const char *path, int n, const float *values) {
    Frame frame(n, -1, -1);
    frame.scalar("density", "kg/m^3", values);
    frame.save(path);
}
void Frame::save(const char *path) const {
    if (impl->grids.empty())
        throw std::runtime_error("No grids selected.");
    // Publish only after the stream and its grid directory are complete.
    std::string tmp = std::string(path) + ".partial";
    try {
        openvdb::io::File file(tmp);
        file.setCompression(openvdb::io::COMPRESS_ZIP | openvdb::io::COMPRESS_ACTIVE_MASK);
        file.write(impl->grids);
        file.close();
        fs::rename(tmp, path);
    } catch (...) {
        std::error_code ignored;
        fs::remove(tmp, ignored);
        throw;
    }
}
Info inspect(const char *path) {
    vdb::initialize();
    vdb::io::File file(path);
    file.open();
    auto grids = file.readAllGridMetadata();
    file.close();
    if (grids->empty())
        throw std::runtime_error("Empty VDB file.");
    auto grid = grids->front();
    int n = grid->metaValue<int32_t>("rf01_width");
    if ((n != 96 && n != 192) || grid->metaValue<int32_t>("rf01_levels") != 300)
        throw std::runtime_error("Invalid RF01 dimensions.");
    auto time = grid->getMetadata<vdb::Int32Metadata>("rf01_seconds");
    auto frame = grid->getMetadata<vdb::Int32Metadata>("rf01_frame");
    bool liquid = false;
    for (auto &g : *grids)
        liquid |= g->getName() == "density";
    auto label = grid->getMetadata<vdb::StringMetadata>("atmosphere");
    return {n, time ? time->value() : -1, frame ? frame->value() : -1, liquid, label && label->value()=="BOMEX"};
}
int width(const char *path) { return inspect(path).width; }
std::vector<float> readVelocity(const char *path, int axis) {
    vdb::initialize();
    vdb::io::File file(path);
    file.open();
    auto grid = vdb::gridPtrCast<vdb::Vec3SGrid>(file.readGrid("vel"));
    file.close();
    if (!grid || grid->getGridClass() != vdb::GRID_STAGGERED || axis < 0 || axis > 2)
        throw std::runtime_error("Expected staggered velocity grid.");
    int n = grid->metaValue<int32_t>("rf01_width");
    if (n != 96 && n != 192)
        throw std::runtime_error("Invalid velocity dimensions.");
    auto access = grid->getConstAccessor();
    std::vector<float> out(n * n * 300);
    for (int z = 0; z < 300; z++)
        for (int y = 0; y < n; y++)
            for (int x = 0; x < n; x++) {
                vdb::Coord coord(x, y, z);
                coord[axis]++;
                out[(z * n + y) * n + x] = access.getValue(coord)[axis];
            }
    return out;
}
std::vector<float> read(const char *path, const char *name) {
    openvdb::initialize();
    openvdb::io::File file(path);
    file.open();
    auto grid = openvdb::gridPtrCast<openvdb::FloatGrid>(file.readGrid(name));
    file.close();
    if (!grid)
        throw std::runtime_error("Expected a float scalar grid.");
    int n = grid->metaValue<int32_t>("rf01_width");
    if ((n != 96 && n != 192) || grid->metaValue<int32_t>("rf01_levels") != 300 || grid->background() != 0)
        throw std::runtime_error("Invalid RF01 density grid.");
    std::vector<float> out(n * n * 300);
    for (auto it = grid->cbeginValueOn(); it; ++it) {
        auto box = it.getBoundingBox();
        auto lo = box.min(), hi = box.max();
        if (lo.x() < 0 || lo.y() < 0 || lo.z() < 0 || hi.x() >= n || hi.y() >= n || hi.z() >= 300)
            throw std::runtime_error("Density outside RF01 domain.");
        for (int z = lo.z(); z <= hi.z(); z++)
            for (int y = lo.y(); y <= hi.y(); y++)
                std::fill_n(&out[(z * n + y) * n + lo.x()], hi.x() - lo.x() + 1, *it);
    }
    return out;
}
} // namespace density
