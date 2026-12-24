#pragma once
#include "live.hpp"
#include <cstddef>
#include <cstdint>
#include <istream>
#include <ostream>

// Little-endian v1. Hash each block independently so a fine-grid restart
// never requires a second copy of the solver state.
namespace rfio {
struct Header {
    uint32_t magic = 0x31304652, version = 1;
    int32_t width, time, inversion, first, interval, checkpoint, fields, minutes;
    float dt, cfl, noise, heat, latent, top;
};
static_assert(sizeof(Header) == 64);
// Write or read one block with its hash. Reading throws if the hash differs.
void block(std::ostream &out, const void *p, size_t n);
void block(std::istream &in, void *p, size_t n);
Header header(const RunConfig &c, int t);
Header readHeader(std::istream &in);
// The settings that continue a saved run. Throws if the file is incomplete.
RunConfig inspect(NSString *path);
} // namespace rfio
