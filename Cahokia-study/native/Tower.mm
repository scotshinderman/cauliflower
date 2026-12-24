// One cloud on RF01's solver: fed from below, or evolved from a given shape.
//
//   Cahokia tower NEW_DIRECTORY SECONDS [name=value ...]
//
// form=DIR/target.f32 starts from a cloud written by Cahokia. If detail.f16 is
// beside it, the flow also carries that full-resolution density, with fresh
// billows where it has stretched too far. Frames are images, or density blocks
// for Cahokia's own renderer with bricks=1. Run without arguments for a check.
#include "engine.hpp"
#include <simd/simd.h>
#include <unistd.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <map>
#include <memory>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>
namespace fs = std::filesystem;

namespace {
// A given shape uses the exporter's 1536 m square. The fed tower is narrower.
constexpr int formN = 384, formH = formN * formN;

struct Params {
    float dt, alpha, time, lapse, humidity, warmth, radius, inflow, gusts, heat, expansion,
        updraft, stir, feed, base;
};
struct Step {
    float dt, alpha;
    int row, mode;
};
struct Report {
    double liquid, area;
    float rate, div, w, top;
};
struct Tower : Engine {
    Buf a, b, m1, a1, rz, params, step0, slice, stats, image, swell;
    id<MTLTexture> fog, light;
    Params settings;
    Buf form; // Unset for a fed tower.
    const float cell;
    const unsigned imageWidth, imageHeight;
    float view[2];
    // Cubic cells, and a projection that allows the cloud to swell.
    static Physics grid(int cells, bool given) {
        const float cell = (given ? 1536.f : 1152.f) / cells;
        Physics result(cells, cell, cell);
        result.swelling = true;
        return result;
    }
    Tower(int cells, Params values, const std::vector<float> &shape)
        : Engine(grid(cells, !shape.empty())), settings(values), cell(physics.dx), imageWidth(shape.empty() ? 800 : 1440),
          imageHeight(shape.empty() ? 1000 : 900) {
        view[0] = shape.empty() ? 780 : 560;
        view[1] = shape.empty() ? 1700 : 860;
        a = buf(2 * V);
        b = buf(2 * V);
        m1 = buf(4 * V);
        a1 = buf(2 * V);
        rz = buf();
        static_assert(sizeof(Params) == 60);
        params = buf(15);
        swell = buf();
        step0 = buf(4);
        slice = buf(2 * N * Z);
        stats = buf(V / 8);
        image = buf(imageWidth * imageHeight);
        fog = texture(MTLPixelFormatR16Float);
        light = texture(MTLPixelFormatRG16Float);
        setLevels();
        *(Step *)step0.contents = {0, 0, N / 2, 0};
        if (!shape.empty())
            setForm(shape);
        store(0, 0);
    }
    // Two box blurs along each axis. The domain edges hold no cloud.
    std::vector<float> smooth(std::vector<float> a, int radius) const {
        std::vector<float> b(a.size());
        for (int pass = 0; pass < 2; pass++)
            for (int stride : {1, N, H}) {
                int length = stride == H ? Z : N;
                dispatch_apply(V / length, DISPATCH_APPLY_AUTO, ^(size_t line) {
                  auto in = const_cast<float *>(a.data()), out = const_cast<float *>(b.data());
                  size_t start = line / stride * length * stride + line % stride;
                  double sum = 0;
                  for (int j = -radius; j < length; j++) {
                      if (j + radius < length)
                          sum += in[start + size_t(j + radius) * stride];
                      if (j > radius)
                          sum -= in[start + size_t(j - radius - 1) * stride];
                      if (j >= 0)
                          out[start + size_t(j) * stride] = float(std::max(0., sum / (2 * radius + 1)));
                  }
                });
                a.swap(b);
            }
        return a;
    }
    void setForm(const std::vector<float> &shape) {
        const int ratio = formN / N;
        std::vector<float> liquid(V);
        for (int k = 0; k < Z / ratio * ratio; k++)
            for (int j = 0; j < formH; j++)
                liquid[size_t(k / ratio) * H + j / formN / ratio * N + j % formN / ratio] +=
                    shape[size_t(k) * formH + j] / (ratio * ratio * ratio);
        auto core = smooth(liquid, std::max(1, int(32 / cell)));
        form = buf(2 * V);
        auto out = (simd_float2 *)form.contents;
        std::vector<double> rows(Z);
        for (int i = 0; i < V; i++) {
            out[i] = {liquid[i], core[i]};
            rows[i / H] += liquid[i];
        }
        double most = *std::max_element(rows.begin(), rows.end());
        int k = 0;
        while (k < Z && rows[k] < .05 * most)
            k++;
        if (!most)
            throw std::runtime_error("The starting shape is empty");
        settings.base = k * cell;
    }
    id<MTLTexture> texture(MTLPixelFormat format) {
        auto d = [MTLTextureDescriptor new];
        d.textureType = MTLTextureType3D;
        d.width = d.height = N;
        d.depth = Z;
        d.pixelFormat = format;
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        d.storageMode = MTLStorageModePrivate;
        id<MTLTexture> result = [gpu.device newTextureWithDescriptor:d];
        if (!result)
            throw std::runtime_error("Metal texture allocation failed");
        return result;
    }
    // RF01's reference atmosphere on this grid's spacing.
    void setLevels() {
        const double pi0 = pow(1.0178, 287. / 1015), tv = 289 * 1.00549;
        auto exner = [&](double z) { return pi0 - 9.81 * z / (1015 * tv); };
        auto rho = [&](double z) { return 1e5 * pow(exner(z), 1015. / 287 - 1) / (287 * tv); };
        for (int k = 0; k < Z; k++) {
            double z = (k + .5) * cell;
            ((Level *)levels.contents)[k] = {float(rho(z)), float(rho(z + .5 * cell)), float(exner(z)),
                                             float(1e5 * pow(exner(z), 1015. / 287))};
        }
    }
    void store(float dt, float alpha) {
        settings.dt = dt;
        settings.alpha = alpha;
        *(Params *)params.contents = settings;
    }
    void start() {
        begin();
        if (form) {
            run(@"formInit", V, {m, a, levels, params, form});
            memset(swell.contents, 0, swell.length);
            projectSwell(m);
        } else
            run(@"towerInit", V, {m, a, levels, params});
        finish();
    }
    // macOS stops work that keeps the screen waiting, so submit in short pieces.
    void split() {
        finish();
        begin();
    }
    // As Engine::project, with a target divergence bound for its first pass.
    void projectSwell(Buf flux) {
        for (int j = 0; j < 4; j++) {
            if (j == 2)
                run(@"thomas", H, {spec, c, levels});
            [enc setBuffer:swell offset:0 atIndex:4];
            run(@"horizontal", V / 3, {spec, flux, p}, j, N / 3);
        }
        run(@"correct", V, {flux, p, levels});
    }
    // Three-stage SSPRK. Projection scratch holds the rates between stages.
    void step(float dt) {
        for (float alpha : {0.f, .75f, 1.f / 3}) {
            store(dt, alpha);
            Buf u = alpha ? m1 : m, q = alpha ? a1 : a;
            begin();
            run(@"thermo", 128 * Z, {q, levels, b});
            split();
            run(@"towerRates", V, {u, q, levels, b, p, c, rz, spec, params});
            split();
            if (form && settings.feed > 0)
                run(@"formFeed", V, {u, q, levels, params, form, p, c, rz, spec});
            run(@"towerEvolve", V, {m, a, m1, a1, p, c, rz, spec, params});
            split();
            run(@"towerSwell", 128 * Z, {b, levels, params, swell});
            projectSwell(m1);
            finish();
        }
        std::swap(m, m1);
        std::swap(a, a1);
        settings.time += dt;
    }
    Report report() {
        begin();
        run(@"thermo", 128 * Z, {a, levels, b});
        run(@"diagnostics", V, {m, a, levels, b, slice, stats, step0});
        finish();
        Report r = {0, 0, 0, 0, 0, 0};
        auto d = (float *)stats.contents;
        for (int i = 0; i < V / 32; i++, d += 4) {
            r.rate = fmax(r.rate, d[0]);
            r.div = fmax(r.div, d[1]);
            r.w = fmax(r.w, d[2]);
            if (d[3])
                throw std::runtime_error("The flow became nonfinite");
        }
        if (r.div > 1e-3 + 3 * settings.expansion)
            throw std::runtime_error("The pressure solve failed");
        return r;
    }
    void measure(Report &r) {
        auto q = (float *)b.contents;
        std::vector<char> covered(H);
        for (int k = 0; k < Z; k++) {
            double sum = 0;
            for (int j = 0; j < H; j++) {
                float value = q[2 * (size_t(k) * H + j) + 1];
                sum += value;
                if (value > 5e-5f) {
                    r.top = (k + 1) * cell;
                    covered[j] = 1;
                }
            }
            r.liquid += sum * ((Level *)levels.contents)[k].rho * cell * cell * cell;
        }
        r.area = std::count(covered.begin(), covered.end(), 1) * double(cell) * cell;
    }
    void encode(NSString *name, MTLSize size, MTLSize group) {
        if (!states[name])
            states[name] = gpu.pipeline(name, constants);
        [enc setComputePipelineState:states[name]];
        [enc setTexture:fog atIndex:0];
        [enc setTexture:light atIndex:1];
        [enc dispatchThreads:size threadsPerThreadgroup:group];
        [enc memoryBarrierWithScope:MTLBarrierScopeTextures];
    }
    void draw(fs::path file) {
        const unsigned frame[] = {imageWidth, imageHeight};
        begin();
        [enc setBuffer:b offset:0 atIndex:0];
        [enc setBuffer:levels offset:0 atIndex:1];
        encode(@"towerFog", MTLSizeMake(N, N, Z), MTLSizeMake(8, 8, 4));
        encode(@"towerShade", MTLSizeMake(N, N, Z), MTLSizeMake(8, 8, 4));
        [enc setBuffer:image offset:0 atIndex:0];
        [enc setBytes:frame length:sizeof frame atIndex:1];
        [enc setBytes:view length:sizeof view atIndex:2];
        encode(@"towerImage", MTLSizeMake(imageWidth, imageHeight, 1), MTLSizeMake(8, 8, 1));
        finish();
        save(file);
    }
    void save(fs::path file) {
        std::ofstream out(file, std::ios::binary);
        out << "P6\n" << imageWidth << " " << imageHeight << "\n255\n";
        auto px = (const char *)image.contents;
        for (unsigned i = 0; i < imageWidth * imageHeight; i++)
            out.write(px + 4 * i, 3);
        out.close();
        if (!out)
            throw std::runtime_error("Cannot write " + file.string());
    }
};

// Names and units match the Tower struct in Tower.metal. cells is the grid width.
std::map<std::string, float> defaults(bool form) {
    // bricks=1 writes density for the viewer, up to two unread frames ahead.
    if (form)
        return {{"cells", 96}, {"bricks", 0}, {"lapse", .0065f}, {"humidity", .92f}, {"warmth", .12f}, {"radius", 0},   {"inflow", 0},
                {"gusts", 0},      {"heat", 0},        {"expansion", .008f}, {"updraft", .1f}, {"stir", 1.1f},
                {"feed", 60},      {"every", 2},
                {"start", 1.03f},  {"stop", 1.4f},     {"relief", .85f}, {"tint", 0}};
    return {{"cells", 96}, {"lapse", .003f}, {"humidity", .9f}, {"warmth", 1.2f}, {"radius", 240}, {"inflow", 5},
            {"gusts", 1.5f},  {"heat", 0},       {"expansion", 0}, {"updraft", 0},  {"stir", 0},
            {"feed", 0},      {"every", 2}};
}
Params params(std::map<std::string, float> v) {
    return {0, 0, 0, v["lapse"], v["humidity"], v["warmth"], v["radius"], v["inflow"], v["gusts"], v["heat"],
            v["expansion"], v["updraft"], v["stir"], v["feed"], 0};
}
// target.f32 from Cahokia: g/m³ in Z, Y, X order.
std::vector<float> readForm(fs::path path) {
    std::vector<float> shape(size_t(formH) * Z);
    std::ifstream in(path, std::ios::binary);
    if (!in || fs::file_size(path) != shape.size() * 4 || !in.read((char *)shape.data(), shape.size() * 4))
        throw std::runtime_error("Expected target.f32 from Cahokia: " + path.string());
    return shape;
}
// The starting state must hold the given liquid and stay divergence free.
void checkForm() {
    std::vector<float> ball(size_t(formH) * Z);
    double expected = 0;
    for (size_t i = 0; i < ball.size(); i++) {
        float x = i % formN - 191.5f, y = i / formN % formN - 191.5f, z = i / formH - 110.f;
        if (x * x + y * y + z * z < 60 * 60)
            ball[i] = 1;
        expected += ball[i] * 64e-3;
    }
    Tower tower(96, params(defaults(true)), ball);
    tower.start();
    auto r = tower.report();
    tower.measure(r);
    printf("given shape: %.6g kg, recovered %.6g kg, w %.2f m/s, div %.2g\n", expected, r.liquid, r.w, r.div);
    if (fabs(r.liquid / expected - 1) > .002 || r.w < .5f || r.w > 10)
        throw std::runtime_error("The starting shape was not reproduced");
}

// Full-resolution density carried by the tower's flow. See Tower.metal.
struct Detail {
    struct Settings {
        float dt, period, age[2], seed[2], start, stop, relief, tint;
    };
    static constexpr int levels = 128;                       // Map cells in height.
    static constexpr int wide = 624, deep = 416, tall = 384; // Preview images, 2 m.
    // The viewer's grid, in this solver's axes. Its blocks hold 8 voxels a side
    // and loose pieces are found in cells of 3, so slabs are a multiple of both.
    static constexpr int row = 864, plane = 544, rows = 540, slab = 48, slabs = 12, brick = 8, coarser = 3;
    const bool bricks; // Write density for the Cahokia viewer in place of images.
    const int N;       // Grid width.
    const int X, Y, height; // Cells used to find loose pieces.
    Tower &tower;
    Settings settings;
    id<MTLTexture> original, first, flow, maps[3], spare, bend, dense, light;
    simd_float3 extent;
    int restarts;
    Buf blocks;
    std::vector<uint8_t> shown; // Fade level of each block in the last frame.
    id<MTLTexture> packed;      // The dense texture as integers.
    double loose; // Cubic metres erased from the last frame.

    Detail(Tower &tower, fs::path file, float start, float stop, float relief, float tint, bool bricks)
        : bricks(bricks), N(tower.N), X(bricks ? row / coarser : wide / 2), Y(bricks ? (plane + 2) / coarser : deep / 2),
          height(bricks ? slab * slabs / coarser : tall / 2), tower(tower),
          settings{0, 80, {0, 40}, {1, 2}, start, stop, relief, tint}, restarts(2),
          blocks(tower.buf((X * Y * height + 3) / 4)), loose(0) {
        original = load(file);
        auto grid = MTLSizeMake(N, N, levels);
        first = make(MTLPixelFormatR16Float, MTLSizeMake(N, N, Z), MTLStorageModePrivate);
        flow = make(MTLPixelFormatRGBA16Float, grid, MTLStorageModePrivate);
        for (auto &map : maps)
            map = make(MTLPixelFormatRGBA32Float, grid, MTLStorageModePrivate);
        spare = make(MTLPixelFormatRGBA32Float, grid, MTLStorageModePrivate);
        bend = make(MTLPixelFormatR16Float, grid, MTLStorageModePrivate);
        if (bricks)
            dense = make(MTLPixelFormatR16Float, MTLSizeMake(row, plane, slab), MTLStorageModeShared);
        else {
            dense = make(MTLPixelFormatRG16Float, MTLSizeMake(wide, deep, tall), MTLStorageModePrivate);
            packed = [dense newTextureViewWithPixelFormat:MTLPixelFormatR32Uint];
            if (!packed)
                throw std::runtime_error("Metal texture view failed");
            light = make(MTLPixelFormatRG16Float, MTLSizeMake(wide / 2, deep / 2, tall / 2), MTLStorageModePrivate);
        }
        tower.begin();
        [tower.enc setBuffer:tower.form offset:0 atIndex:0];
        pass(@"startFog", {first}, MTLSizeMake(N, N, Z));
        for (auto map : maps)
            clear(map);
        pass(@"distortMap", {maps[0], bend}, grid);
        tower.finish();
    }
    id<MTLTexture> make(MTLPixelFormat format, MTLSize size, MTLStorageMode storage) {
        auto d = [MTLTextureDescriptor new];
        d.textureType = MTLTextureType3D;
        d.width = size.width;
        d.height = size.height;
        d.depth = size.depth;
        d.pixelFormat = format;
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        d.storageMode = storage;
        if (format == MTLPixelFormatRG16Float)
            d.usage |= MTLTextureUsagePixelFormatView;
        id<MTLTexture> result = [tower.gpu.device newTextureWithDescriptor:d];
        if (!result)
            throw std::runtime_error("Metal texture allocation failed");
        return result;
    }
    // Keep only the rows up to the cloud top.
    id<MTLTexture> load(fs::path file) {
        constexpr size_t layer = size_t(row) * plane;
        std::ifstream in(file, std::ios::binary);
        if (!in || fs::file_size(file) != layer * rows * 2)
            throw std::runtime_error("Expected detail.f16 from Cahokia: " + file.string());
        std::vector<uint16_t> data(layer);
        int top = 0;
        for (int k = 0; k < rows; k++) {
            if (!in.read((char *)data.data(), layer * 2))
                throw std::runtime_error("Cannot read " + file.string());
            if (std::any_of(data.begin(), data.end(), [](uint16_t v) { return v & 0x7fff; }))
                top = k + 1;
        }
        if (!top)
            throw std::runtime_error("The starting detail is empty");
        auto result = make(MTLPixelFormatR16Float, MTLSizeMake(row, plane, top), MTLStorageModeShared);
        in.seekg(0);
        for (int k = 0; k < top; k++) {
            in.read((char *)data.data(), layer * 2);
            [result replaceRegion:MTLRegionMake3D(0, 0, k, row, plane, 1)
                      mipmapLevel:0
                            slice:0
                        withBytes:data.data()
                      bytesPerRow:row * 2
                    bytesPerImage:layer * 2];
        }
        extent = simd_float3{row, plane, float(top)} * (4.f / 3);
        return result;
    }
    void pass(NSString *name, std::initializer_list<id<MTLTexture>> textures, MTLSize size) {
        auto &state = tower.states;
        if (!state[name])
            state[name] = tower.gpu.pipeline(name, tower.constants);
        [tower.enc setComputePipelineState:state[name]];
        int i = 0;
        for (auto texture : textures)
            [tower.enc setTexture:texture atIndex:i++];
        [tower.enc dispatchThreads:size threadsPerThreadgroup:MTLSizeMake(8, 8, size.depth > 1 ? 4 : 1)];
        [tower.enc memoryBarrierWithScope:MTLBarrierScopeTextures];
    }
    void coarse(id<MTLTexture> target) {
        [tower.enc setBuffer:tower.b offset:0 atIndex:0];
        [tower.enc setBuffer:tower.levels offset:0 atIndex:1];
        pass(@"towerFog", {target}, MTLSizeMake(N, N, Z));
    }
    void clear(id<MTLTexture> map) { pass(@"clearMap", {map}, MTLSizeMake(N, N, levels)); }
    // Carry the maps through the latest velocity for dt seconds.
    void advance(float dt) {
        settings.dt = dt;
        auto grid = MTLSizeMake(N, N, levels);
        tower.begin();
        [tower.enc setBuffer:tower.m offset:0 atIndex:0];
        [tower.enc setBuffer:tower.levels offset:0 atIndex:1];
        pass(@"flowTexture", {flow}, grid);
        for (auto &map : maps) {
            [tower.enc setBytes:&settings length:sizeof settings atIndex:0];
            pass(@"moveMap", {flow, map, spare}, grid);
            std::swap(map, spare);
        }
        // A map restarts while its billows are sunk out of sight.
        for (int i = 0; i < 2; i++) {
            settings.age[i] += dt;
            if (settings.age[i] >= settings.period) {
                settings.age[i] = 0;
                settings.seed[i] = ++restarts;
                clear(maps[i + 1]);
            }
        }
        pass(@"distortMap", {maps[0], bend}, grid);
        tower.finish();
    }
    // Hide all but the largest connected piece. Takes occupied cells in blocks and
    // leaves a fade level in each, from 0 for hidden to 12 for shown.
    void separate() {
        const int X = this->X, Y = this->Y, height = this->height, count = X * Y * height;
        auto cells = (uint8_t *)blocks.contents;
        std::vector<int> piece, body;
        size_t total = 0;
        for (int first = 0; first < count; first++) {
            if (cells[first] != 1)
                continue;
            piece.assign(1, first);
            cells[first] = 2;
            for (size_t n = 0; n < piece.size(); n++) {
                int i = piece[n], x = i % X, y = i / X % Y;
                auto visit = [&](bool inside, int next) {
                    if (inside && cells[next] == 1) {
                        cells[next] = 2;
                        piece.push_back(next);
                    }
                };
                visit(x > 0, i - 1);
                visit(x < X - 1, i + 1);
                visit(y > 0, i - X);
                visit(y < Y - 1, i + X);
                visit(i >= X * Y, i - X * Y);
                visit(i < count - X * Y, i + X * Y);
            }
            total += piece.size();
            if (piece.size() > body.size())
                piece.swap(body);
        }
        for (int i = 0; i < count; i++)
            cells[i] = cells[i] != 0;
        for (int i : body)
            cells[i] = 2;
        // A piece that breaks off fades out, and one that joins fades in. A
        // piece that was never attached stays hidden. Look at the neighbors in
        // the last frame too, because the cloud moves.
        std::vector<uint8_t> next(count, 12);
        const bool first = shown.empty();
        dispatch_apply(height, DISPATCH_APPLY_AUTO, ^(size_t z) {
          for (int i = int(z) * X * Y; i < int(z + 1) * X * Y; i++) {
              if (!cells[i] || (cells[i] == 2 && (first || shown[i] == 12)))
                  continue;
              int most = 0, x = i % X, y = i / X % Y;
              if (!first)
                  for (int c = std::max(0, int(z) - 1); c <= std::min(height - 1, int(z) + 1); c++)
                      for (int b = std::max(0, y - 1); b <= std::min(Y - 1, y + 1); b++)
                          for (int a = std::max(0, x - 1); a <= std::min(X - 1, x + 1); a++)
                              most = std::max(most, int(shown[(c * Y + b) * X + a]));
              const_cast<uint8_t *>(next.data())[i] = cells[i] == 2 ? std::min(12, most + 1) : std::max(0, most - 1);
          }
        });
        loose = double(total - body.size()) * 64;
        shown.resize(count);
        for (int i = 0; i < count; i++) {
            shown[i] = cells[i] ? next[i] : 0;
            cells[i] = next[i];
        }
    }
    // Evaluate the density for some layers of a grid, given its first corner and
    // cell width.
    void sample(unsigned from, unsigned count, simd_float4 grid) {
        // A few layers at a time. See Tower::split.
        constexpr unsigned most = 8;
        for (unsigned done = 0; done < count; done += most)
            sampleLayers(from + done, bricks ? done : from + done, std::min(most, count - done), grid);
    }
    void sampleLayers(unsigned from, unsigned offset, unsigned count, simd_float4 grid) {
        tower.begin();
        [tower.enc setBytes:&settings length:sizeof settings atIndex:0];
        [tower.enc setBytes:&extent length:sizeof extent atIndex:1];
        [tower.enc setBytes:&from length:4 atIndex:2];
        [tower.enc setBytes:&offset length:4 atIndex:3];
        [tower.enc setBytes:&grid length:sizeof grid atIndex:4];
        pass(@"denseFog", {tower.fog, original, first, maps[0], maps[1], maps[2], bend, dense},
             MTLSizeMake(dense.width, dense.height, count));
        tower.finish();
    }
    // A frame for readBlocks in Sparse.mm: a count, then for each occupied block
    // its three coordinates and 512 half floats with Z varying fastest. Axes are the
    // viewer's. Its Y is up and its Z runs against this solver's Y.
    struct Brick {
        int32_t at[3];
        _Float16 value[brick * brick * brick];
    };
    void write(fs::path file) {
        constexpr int across = row / brick, deepBricks = plane / brick;
        constexpr size_t layer = size_t(row) * plane;
        constexpr float density = 10; // Inverse of the shader's extinction.
        tower.begin();
        coarse(tower.fog);
        tower.finish();
        // Collect the blocks and mark occupied cells, one slab at a time.
        auto cells = (uint8_t *)blocks.contents;
        memset(cells, 0, blocks.length);
        std::vector<_Float16> data(layer * slab);
        std::vector<Brick> out;
        for (int s = 0; s < slabs; s++) {
            sample(s * slab, slab, {192, 404, 180, 4.f / 3});
            [dense getBytes:data.data()
                bytesPerRow:row * 2
              bytesPerImage:layer * 2
                 fromRegion:MTLRegionMake3D(0, 0, 0, row, plane, slab)
                mipmapLevel:0
                      slice:0];
            for (int k = 0; k < slab && s * slab + k < rows; k++)
                for (int j = 0; j < plane; j++)
                    for (int i = 0; i < row; i++)
                        // Haze is no link. See denseBlocks.
                        if (data[k * layer + j * row + i] > .02f)
                            cells[((s * slab + k) / coarser * Y + j / coarser) * X + i / coarser] = 1;
            for (int n = 0; n < slab / brick * deepBricks * across; n++) {
                int x = n % across, z = n / across % deepBricks, y = n / across / deepBricks;
                Brick b = {{x, s * slab / brick + y, z}, {}};
                bool any = false;
                for (int v = 0; v < brick * brick * brick; v++) {
                    int i = x * brick + v / 64, k = y * brick + v / 8 % 8, j = plane - 1 - (z * brick + v % 8);
                    if (s * slab + k >= rows)
                        continue;
                    b.value[v] = _Float16(data[k * layer + j * row + i] * density);
                    any |= b.value[v] > 0;
                }
                if (any)
                    out.push_back(b);
            }
        }
        separate();
        // Fade the pieces that have come loose.
        for (auto &b : out)
            for (int v = 0; v < brick * brick * brick; v++) {
                int i = b.at[0] * brick + v / 64, k = b.at[1] * brick + v / 8 % 8,
                    j = plane - 1 - (b.at[2] * brick + v % 8);
                b.value[v] *= cells[(k / coarser * Y + j / coarser) * X + i / coarser] / 12.f;
            }
        // The viewer reads this folder while it fills, so rename when complete.
        auto partial = file;
        partial += ".partial";
        std::ofstream f(partial, std::ios::binary);
        int32_t count = int32_t(out.size());
        f.write((const char *)&count, sizeof count);
        f.write((const char *)out.data(), out.size() * sizeof(Brick));
        f.close();
        if (!f)
            throw std::runtime_error("Cannot write " + file.string());
        fs::rename(partial, file);
    }
    void draw(fs::path file) {
        tower.begin();
        coarse(tower.fog);
        tower.finish();
        for (unsigned from = 0; from < tall; from += 64)
            sample(from, 64, {144, 352, 160, 2});
        tower.begin();
        [tower.enc setBuffer:blocks offset:0 atIndex:0];
        pass(@"denseBlocks", {dense}, MTLSizeMake(wide / 2, deep / 2, tall / 2));
        tower.finish();
        separate();
        tower.begin();
        [tower.enc setBuffer:blocks offset:0 atIndex:0];
        pass(@"fadeLoose", {packed}, MTLSizeMake(wide, deep, tall));
        tower.finish();
        for (unsigned slab = 0; slab < tall / 2; slab += 32) {
            tower.begin();
            [tower.enc setBytes:&slab length:4 atIndex:0];
            pass(@"denseShade", {dense, light}, MTLSizeMake(wide / 2, deep / 2, 32));
            tower.finish();
        }
        const unsigned frame[] = {tower.imageWidth, tower.imageHeight};
        tower.begin();
        [tower.enc setBuffer:tower.image offset:0 atIndex:0];
        [tower.enc setBytes:frame length:sizeof frame atIndex:1];
        [tower.enc setBytes:tower.view length:sizeof tower.view atIndex:2];
        [tower.enc setBytes:&settings length:sizeof settings atIndex:3];
        pass(@"denseImage", {dense, light}, MTLSizeMake(frame[0], frame[1], 1));
        tower.finish();
        tower.save(file);
    }
};

} // namespace

int commandTower(int argc, char **argv) {
    @autoreleasepool {
        try {
            if (argc == 2)
                throw std::runtime_error("Cahokia tower NEW_DIRECTORY SECONDS [name=value ...]");
            std::map<std::string, float> values = defaults(false);
            std::string source;
            for (int i = 3; i < argc; i++)
                if (std::string(argv[i]).rfind("form=", 0) == 0)
                    source = argv[i] + 5;
            if (!source.empty())
                values = defaults(true);
            for (int i = 3; i < argc; i++) {
                std::string word = argv[i];
                auto at = word.find('=');
                if (word.rfind("form=", 0) == 0)
                    continue;
                if (at == std::string::npos || !values.count(word.substr(0, at)))
                    throw std::runtime_error("Unknown setting " + word);
                values[word.substr(0, at)] = std::stof(word.substr(at + 1));
            }
            if (argc == 1)
                checkForm();
            Tower tower(int(values["cells"]), params(values), source.empty() ? std::vector<float>() : readForm(source));
            const float cell = tower.cell;
            tower.start();
            // Use the full-resolution density when it was exported too.
            std::unique_ptr<Detail> detail;
            auto fine = fs::path(source).replace_filename("detail.f16");
            if (!source.empty() && fs::exists(fine))
                detail = std::make_unique<Detail>(tower, fine, values["start"], values["stop"], values["relief"],
                                                  values["tint"], values["bricks"] != 0);
            const bool bricks = values.count("bricks") && values["bricks"];
            if (bricks && !detail)
                throw std::runtime_error("bricks=1 needs detail.f16 beside the form");
            if (argc == 1) {
                // The still surroundings must stay cloudless, then the source
                // must make rising cloud without breaking the projection.
                auto r = tower.report();
                tower.measure(r);
                if (r.liquid || r.w)
                    throw std::runtime_error("The surroundings are not clear and still");
                for (int i = 0; i < 90; i++)
                    tower.step(.5f);
                r = tower.report();
                tower.measure(r);
                printf("45 s: w %.2f m/s, liquid %.3g kg, div %.2g\n", r.w, r.liquid, r.div);
                if (r.w < 1 || r.liquid <= 0)
                    throw std::runtime_error("The source did not start a cloud");
                return 0;
            }
            fs::path folder = argv[1];
            const pid_t parent = getppid();
            int seconds = std::stoi(argv[2]), every = int(values["every"]);
            if (seconds < 1 || every < 1 || !fs::create_directory(folder))
                throw std::runtime_error("Use a new directory and positive times");
            std::ofstream json(folder / "run.json"), log(folder / "stats.csv");
            json << "{\"cell_m\": " << cell << ", \"seconds\": " << seconds;
            for (auto &[name, value] : values)
                json << ", \"" << name << "\": " << value;
            if (!source.empty())
                json << ", \"form\": \"" << fs::path(source).filename().string() << "\"";
            json << "}\n";
            json.close();
            log << "seconds,peak_w,cloud_top_m,area_m2,liquid_kg,loose_m3,divergence,steps,wall_s" << std::endl;
            auto begun = std::chrono::steady_clock::now();
            int steps = 0;
            float pending = 0; // Seconds the material maps are behind.
            auto now = tower.report();
            for (int frame = 0; frame * every <= seconds; frame++) {
                @autoreleasepool {
                    float target = frame * every;
                    while (target - tower.settings.time > 1e-3f) {
                        @autoreleasepool {
                            float dt = std::min({target - tower.settings.time, .5f, .7f / fmax(.01f, now.rate)});
                            tower.step(dt);
                            now = tower.report();
                            steps++;
                            pending += dt;
                            if (detail && pending >= 1)
                                detail->advance(std::exchange(pending, 0.f));
                        }
                    }
                    tower.measure(now);
                    if (detail && pending > 0)
                        detail->advance(std::exchange(pending, 0.f));
                    char name[16];
                    snprintf(name, sizeof name, bricks ? "%04d.bricks" : "%04d.ppm", frame);
                    if (bricks) {
                        // Take turns on the GPU. The reader deletes a frame once
                        // it has drawn it. Stop if the reader has gone.
                        detail->write(folder / name);
                        while (fs::exists(folder / name)) {
                            if (getppid() != parent)
                                return 1;
                            usleep(5000);
                        }
                    } else if (detail)
                        detail->draw(folder / name);
                    else
                        tower.draw(folder / name);
                    double wall = std::chrono::duration<double>(std::chrono::steady_clock::now() - begun).count();
                    log << target << "," << now.w << "," << now.top << "," << now.area << "," << now.liquid
                        << "," << (detail ? detail->loose : 0) << "," << now.div << "," << steps << "," << wall << std::endl;
                    if (!log)
                        throw std::runtime_error("Cannot write the statistics");
                }
            }
        } catch (const std::exception &e) {
            fprintf(stderr, "%s\n", e.what());
            return 1;
        }
    }
    return 0;
}
