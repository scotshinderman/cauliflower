#include "Cloud.hpp"
#include <algorithm>
#include <cmath>
#include <fstream>
#include <stdexcept>
namespace cloud {
size_t Grid::count() const { return size_t(nx) * ny * nz; }
static std::vector<unsigned char> encode(const Image &img, float stops, float filmic, bool viewer) {
    const float gain = 2.2f * std::exp2(stops);
    std::vector<unsigned char> bytes;
    bytes.reserve(img.pixels.size() * 3);
    for (const auto &pixel : img.pixels)
        for (int c = 0; c < 3; c++) {
            float linear = pixel[c] * gain;
            if (!std::isfinite(linear) || linear < 0)
                throw std::runtime_error("Invalid radiance");
            // Blend two displayable endpoints. Blending raw HDR values
            // before clipping left bright pixels stuck at white for most
            // of the slider travel. The rational curve joins at middle gray
            // with unit slope and approaches white asymptotically.
            constexpr float knee = .18f;
            if (viewer && filmic > 0 && linear > knee) {
                float excess = linear - knee;
                float soft = knee + (1-knee) * (excess / (1-knee+excess));
                float clipped = std::min(linear, 1.f);
                linear = clipped + filmic * (soft - clipped);
            } else if (!viewer && filmic > 0 && linear > .5f) {
                float shoulder = 1.f - .5f * std::exp(-2.f * (linear - .5f));
                linear += filmic * (shoulder - linear);
            }
            float srgb =
                linear <= .0031308f ? 12.92f * linear : 1.055f * std::pow(linear, 1 / 2.4f) - .055f;
            bytes.push_back(std::lround(255 * std::clamp(srgb, 0.f, 1.f)));
        }
    return bytes;
}
std::vector<unsigned char> Image::rgb(float stops, float filmic) const {
    return encode(*this, stops, filmic, false);
}
std::vector<unsigned char> Image::displayRgb(float stops, float filmic) const {
    return encode(*this, stops, std::clamp(filmic, 0.f, 1.f), true);
}
void Image::write(const std::string &path) const {
    auto bytes = rgb();
    std::ofstream out(path + ".ppm", std::ios::binary), hdr(path + ".pfm", std::ios::binary);
    out << "P6\n" << width << " " << height << "\n255\n";
    out.write((const char *)bytes.data(), bytes.size());
    // PFM is bottom-up with little endian RGB float samples on this platform.
    hdr << "PF\n" << width << " " << height << "\n-1.0\n";
    for (int y = height - 1; y >= 0; y--)
        for (unsigned x = 0; x < width; x++)
            hdr.write((const char *)pixels[y * width + x].data(), 12);
    out.close();
    hdr.close();
    if (!out || !hdr)
        throw std::runtime_error("Cannot write " + path);
}
} // namespace cloud
