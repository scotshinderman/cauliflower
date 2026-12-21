#include "Cloud.hpp"
#include <algorithm>
#include <cmath>
#include <fstream>
#include <stdexcept>
namespace cloud {
std::vector<unsigned char> Image::rgb(float stops, float filmic) const {
    const float gain = 2.2f * std::exp2(stops);
    std::vector<unsigned char> bytes;
    bytes.reserve(pixels.size() * 3);
    for (const auto &pixel : pixels)
        for (int c = 0; c < 3; c++) {
            float linear = pixel[c] * gain;
            if (!std::isfinite(linear) || linear < 0)
                throw std::runtime_error("Invalid radiance");
            // Smooth highlight shoulder starting at half display white.
            // Blend in linear light, before the sRGB transfer and clipping.
            if (filmic > 0 && linear > .5f) {
                float shoulder = 1.f - .5f * std::exp(-2.f * (linear - .5f));
                linear += filmic * (shoulder - linear);
            }
            float srgb =
                linear <= .0031308f ? 12.92f * linear : 1.055f * std::pow(linear, 1 / 2.4f) - .055f;
            bytes.push_back(std::lround(255 * std::clamp(srgb, 0.f, 1.f)));
        }
    return bytes;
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
