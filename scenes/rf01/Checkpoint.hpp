#pragma once
#include "live.hpp"
#include <CommonCrypto/CommonDigest.h>
#include <cmath>
#include <fstream>
#include <stdexcept>
#include <cstring>

// Little-endian v1. Hash each block independently so a fine-grid restart
// never requires a second copy of the solver state.
namespace rfio {
struct Header {
    uint32_t magic = 0x31304652, version = 1;
    int32_t width, time, inversion, first, interval, checkpoint, fields, minutes;
    float dt, cfl, noise, heat, latent, top;
};
static_assert(sizeof(Header) == 64);
inline void block(std::ostream &out, const void *p, size_t n) {
    unsigned char digest[32];
    CC_SHA256(p, CC_LONG(n), digest);
    out.write((const char *)p, n);
    out.write((const char *)digest, 32);
}
inline void block(std::istream &in, void *p, size_t n) {
    unsigned char expected[32], actual[32];
    if (!in.read((char *)p, n) || !in.read((char *)expected, 32))
        throw std::runtime_error("Cannot read RF01 checkpoint. The file may be incomplete.");
    CC_SHA256(p, CC_LONG(n), actual);
    if (memcmp(actual, expected, 32))
        throw std::runtime_error("Checkpoint checksum failed.");
}
inline Header header(const RunConfig &c, int t) {
    return {0x31304652, c.bomex ? 2u : 1u,         c.width, t,     c.inversion, c.first,    c.interval, c.checkpoint,
            c.fields,   c.minutes, c.dt,    c.cfl, c.amplitude, c.sensible, c.latent,   c.top};
}
inline Header readHeader(std::istream &in) {
    Header h;
    block(in, &h, sizeof h);
    if (h.magic != 0x31304652 || (h.version != 1 && h.version != 2) || (h.width != 96 && h.width != 192) || h.minutes < 1 ||
        h.minutes > 1440 || h.time < 0 || h.time > h.minutes * 60 || h.first < 0 || h.first > h.time ||
        h.interval < 1 || h.interval > 86400 || h.checkpoint < 1 || h.checkpoint > 86400 || h.fields < 0 ||
        h.fields > 127 || (h.inversion != 0 && h.inversion != 1) ||
        !(h.dt >= .25f && h.dt <= 4 && h.cfl >= .2f && h.cfl <= .65f && h.noise >= 0 && h.noise <= .2f &&
          h.heat >= 0 && h.heat <= 60 && h.latent >= 0 && h.latent <= 250 && h.top >= 0 && h.top <= 130))
        throw std::runtime_error("Unsupported or invalid RF01 checkpoint.");
    return h;
}
inline RunConfig inspect(NSString *path) {
    std::ifstream file(path.fileSystemRepresentation, std::ios::binary);
    auto h = readHeader(file);
    file.seekg(0, std::ios::end);
    if (file.tellg() != std::streamoff(sizeof(Header) + 4 * 32 + 300 * 16 + 24LL * h.width * h.width * 300))
        throw std::runtime_error("Incomplete checkpoint or incorrect file length.");
    RunConfig c;
    c.bomex = h.version == 2;
    c.width = h.width;
    c.inversion = h.inversion;
    c.dt = h.dt;
    c.cfl = h.cfl;
    c.amplitude = h.noise;
    c.sensible = h.heat;
    c.latent = h.latent;
    c.top = h.top;
    c.first = h.first;
    c.interval = h.interval;
    c.checkpoint = h.checkpoint;
    c.fields = h.fields;
    c.minutes = h.time < h.minutes * 60 ? h.minutes : std::min(1440, h.minutes + 30);
    c.restart = path;
    c.resume = h.time;
    return c;
}
} // namespace rfio
