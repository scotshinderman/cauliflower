#include "Recording.hpp"
#include "DensityVDB.hpp"
#include <algorithm>
#include <cstdio>
#include <fstream>
#include <stdexcept>

void restore(Sim &s, const RunConfig &c) {
    std::ifstream in(c.restart.fileSystemRepresentation, std::ios::binary);
    auto h = rfio::readHeader(in);
    if ((h.version == 2) != c.bomex || h.width != s.N || h.time != c.resume || h.inversion != c.inversion || h.dt != c.dt || h.cfl != c.cfl ||
        h.noise != c.amplitude || h.heat != c.sensible || h.latent != c.latent || h.top != c.top)
        throw std::runtime_error("Checkpoint settings changed after selection.");
    rfio::block(in, s.levels.contents, sizeof(Level) * Z);
    rfio::block(in, s.m.contents, 4 * s.V * sizeof(float));
    rfio::block(in, s.a.contents, 2 * s.V * sizeof(float));
    if (in.peek() != EOF)
        throw std::runtime_error("Unexpected checkpoint data.");
}
void checkpoint(Sim &s, const RunConfig &c, int t, NSString *path) {
    NSString *tmp = [path stringByAppendingString:@".partial"];
    try {
        std::ofstream out;
        out.exceptions(std::ios::failbit | std::ios::badbit);
        out.open(tmp.fileSystemRepresentation, std::ios::binary);
        auto h = rfio::header(c, t);
        rfio::block(out, &h, sizeof h);
        rfio::block(out, s.levels.contents, sizeof(Level) * Z);
        rfio::block(out, s.m.contents, 4 * s.V * sizeof(float));
        rfio::block(out, s.a.contents, 2 * s.V * sizeof(float));
        out.close();
        if (rename(tmp.fileSystemRepresentation, path.fileSystemRepresentation))
            throw std::runtime_error("rename");
    } catch (...) {
        [NSFileManager.defaultManager removeItemAtPath:tmp error:nil];
        throw std::runtime_error("Checkpoint write failed. Check available space and permissions.");
    }
}
void writeData(NSData *data, NSString *path) {
    NSError *error = nil;
    if (!data || ![data writeToFile:path options:NSDataWritingAtomic error:&error])
        throw std::runtime_error(error ? error.localizedDescription.UTF8String
                                       : "Could not encode recording.");
}
static NSArray *fieldNames() { return @[ @"lwc", @"u", @"v", @"w", @"theta_l", @"qt", @"ql" ]; }
// Preserve the absolute schedule across restarts but start each folder at frame zero.
static int firstSample(const RunConfig &c) {
    int skipped = (std::max(0, c.resume - c.first) + c.interval - 1) / c.interval;
    return c.first + skipped * c.interval;
}
void beginRecording(const RunConfig &c) {
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:c.directory
                                 withIntermediateDirectories:NO
                                                  attributes:nil
                                                       error:&error])
        throw std::runtime_error(error.localizedDescription.UTF8String);
    NSMutableArray *fields = [NSMutableArray array];
    for (int k = 0; k < 7; k++)
        if (c.fields & (1 << k))
            [fields addObject:fieldNames()[k]];
    if (c.sparse) {
        [fields removeAllObjects];
        if (c.fields & Liquid)
            [fields addObject:@"density"];
        if (c.fields & Velocity)
            [fields addObject:@"vel"];
        if (c.fields & ThetaL)
            [fields addObject:@"theta_l"];
        if (c.fields & Qt)
            [fields addObject:@"qt"];
        if (c.fields & Ql)
            [fields addObject:@"ql"];
    }
    NSDictionary *info = @{
        @"version" : @3,
        @"first_capture_s" : @(firstSample(c)),
        @"frame_pattern" : c.sparse ? @"rf.%04d.vdb" : @"<seconds>.<field>",
        @"density_file" : c.sparse ? @"vdb" : @"lwc",
        @"width" : @(c.width),
        @"height" : @(Z),
        @"case" : c.bomex ? @"BOMEX" : @"RF01",
        @"dx_m" : @(c.dx()),
        @"dz_m" : @(c.bomex ? 10 : 5),
        @"format" : c.sparse ? @"OpenVDB float32, one file per capture"
                             : @"Raw float32 little endian, x fastest, then y, then z",
        @"fields" : fields,
        @"units" : @{
            @"density" : @"kg/m3",
            @"vel" : @"m/s staggered MAC",
            @"lwc" : @"kg/m3",
            @"u" : @"m/s +x face",
            @"v" : @"m/s +y face",
            @"w" : @"m/s +z face",
            @"theta_l" : @"K",
            @"qt" : @"kg/kg",
            @"ql" : @"kg/kg"
        },
        @"resume_s" : @(c.resume),
        @"start_s" : @(c.first),
        @"end_s" : @(c.end()),
        @"interval_s" : @(c.interval),
        @"checkpoint_s" : @(c.checkpoint),
        @"dt" : @(c.dt),
        @"cfl" : @(c.cfl),
        @"noise" : @(c.amplitude),
        @"sensible" : c.bomex ? [NSNull null] : @(c.sensible),
        @"latent" : c.bomex ? [NSNull null] : @(c.latent),
        @"top" : c.bomex ? [NSNull null] : @(c.top),
        @"inversion" : @(c.inversion)
    };
    writeData([NSJSONSerialization dataWithJSONObject:info options:NSJSONWritingPrettyPrinted error:nil],
              [c.directory stringByAppendingPathComponent:@"run.json"]);
}
// Scratch for one component only. Checkpoints retain unconverted prognostic
// values. Exported fields instead use physical units for offline analysis.
static NSData *component(Sim &s, int field) {
    const int H = s.H, V = s.V;
    auto raw = [NSMutableData dataWithLength:V * sizeof(float)];
    auto dst = (float *)raw.mutableBytes;
    auto l = (const Level *)s.levels.contents;
    auto a = (const float *)s.a.contents, b = (const float *)s.b.contents, m = (const float *)s.m.contents;
    for (int i = 0; i < V; i++) {
        switch (field) {
        case Liquid:
            dst[i] = l[i / H].rho * b[2 * i + 1];
            break;
        case U:
            dst[i] = m[4 * i] / l[i / H].rho;
            break;
        case VWind:
            dst[i] = m[4 * i + 1] / l[i / H].rho;
            break;
        case W:
            dst[i] = m[4 * i + 2] / l[i / H].upper;
            break;
        case ThetaL:
            dst[i] = 289 + a[2 * i];
            break;
        case Qt:
            dst[i] = .009f + .001f * a[2 * i + 1];
            break;
        case Ql:
            dst[i] = b[2 * i + 1];
            break;
        }
    }
    return raw;
}
id captureLive(Sim &s, const RunConfig &c, int t) {
    if (!c.disk) {
        NSError *error = nil;
        auto packed =
            [component(s, Liquid) compressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZFSE error:&error];
        if (!packed)
            throw std::runtime_error(error.localizedDescription.UTF8String);
        return packed;
    }
    auto prefix = [c.directory stringByAppendingPathComponent:[NSString stringWithFormat:@"%d", t]];
    if (c.saveState(t))
        checkpoint(s, c, t, [prefix stringByAppendingPathExtension:@"rf01"]);
    NSString *liquid = nil;
    if (c.fields && c.due(t, c.interval)) {
#ifdef RF01_VDB
        if (c.sparse) {
            int index = (t - firstSample(c)) / c.interval;
            auto name = [c.directory
                stringByAppendingPathComponent:[NSString stringWithFormat:@"rf.%04d.vdb", index]];
            density::Frame frame(s.N, t, index, c.bomex);
            for (int field : {Liquid, ThetaL, Qt, Ql})
                if (c.fields & field)
                    @autoreleasepool {
                        const char *key = field == Liquid   ? "density"
                                          : field == ThetaL ? "theta_l"
                                          : field == Qt     ? "qt"
                                                            : "ql";
                        const char *units = field == Liquid ? "kg/m^3" : field == ThetaL ? "K" : "kg/kg";
                        auto data = component(s, field);
                        frame.scalar(key, units, (const float *)data.bytes);
                    }
            if (c.fields & Velocity)
                @autoreleasepool {
                    auto u = component(s, U), v = component(s, VWind), w = component(s, W);
                    frame.velocity((const float *)u.bytes, (const float *)v.bytes, (const float *)w.bytes);
                }
            frame.save(name.fileSystemRepresentation);
            return (c.fields & Liquid) ? name : nil;
        }
#endif
        for (int k = 0; k < 7; k++)
            if (c.fields & (1 << k))
                @autoreleasepool {

                    auto name = [prefix stringByAppendingPathExtension:fieldNames()[k]];
                    writeData(component(s, 1 << k), name);
                    if (!k)
                        liquid = name;
                }
    }
    return liquid;
}
