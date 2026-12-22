#include "SeedParameters.hpp"
#include <charconv>
#include <cmath>
#include <sstream>

namespace cloud {
namespace {
constexpr std::array<SeedFieldSpec, SeedParameters::fieldCount> kSpecs = {{
    {"Shape seed", 0, 1000000, true, nullptr},
    {"Length", .2, 8, false, nullptr},
    {"Width", .1, 2, false, nullptr},
    {"Distortion", 0, 3, false, nullptr},
    {"Offset", 0, 1000000, true, nullptr},
    {"Lift", 0, 2, false, nullptr},
    {"Min radius", .1, 4, false, nullptr},
    {"Max radius", .1, 4, false, nullptr},
    {"Generations", 1, 6, true, nullptr},
    {"Element size", .01, 1000, false, nullptr},
    {"Amplitude", 0, 100, false, nullptr},
    {"Roughness", 0, 1, false, nullptr},
    {"Lacunarity", 1.8, 3, false, nullptr},
    {"Octaves", 0, 12, true, nullptr},
    {"Raw (0/1)", 0, 1, true, "0 remaps noise using its distribution. 1 uses the raw noise."},
    {"Noise seed", -1, 4294967295., true,
     "−1 follows the main seed. Use 0 to 4294967295 for Mountain only."},
}};

std::string formatFloat(float v) {
    std::ostringstream out;
    out << v;
    return out.str();
}

bool parseDoubleExact(std::string_view text, double &out) {
    if (text.empty())
        return false;
    std::string copy(text);
    char *end = nullptr;
    out = std::strtod(copy.c_str(), &end);
    return end == copy.c_str() + copy.size() && std::isfinite(out);
}
} // namespace

const std::array<SeedFieldSpec, SeedParameters::fieldCount> &SeedParameters::specs() {
    return kSpecs;
}

SeedParameters SeedParameters::defaults(uint32_t seed) {
    SeedParameters p;
    p.seed = seed;
    return p;
}

std::optional<SeedParameters> SeedParameters::parseKey(std::string_view key) {
    if (key.empty())
        return std::nullopt;
    std::vector<std::string_view> parts;
    size_t pos = 0;
    while (pos <= key.size()) {
        size_t comma = key.find(',', pos);
        if (comma == std::string_view::npos) {
            parts.push_back(key.substr(pos));
            break;
        }
        parts.push_back(key.substr(pos, comma - pos));
        pos = comma + 1;
    }
    if (parts.size() != 1 && parts.size() != 17)
        return std::nullopt;
    uint64_t seedVal = 0;
    auto [ptr, ec] = std::from_chars(parts[0].data(), parts[0].data() + parts[0].size(), seedVal);
    if (ec != std::errc{} || ptr != parts[0].data() + parts[0].size() || seedVal > UINT32_MAX)
        return std::nullopt;
    SeedParameters p = defaults(static_cast<uint32_t>(seedVal));
    if (parts.size() == 1)
        return p;
    double v[fieldCount]{};
    for (size_t i = 0; i < fieldCount; ++i) {
        if (!parseDoubleExact(parts[i + 1], v[i]))
            return std::nullopt;
        const auto &s = kSpecs[i];
        if (!(v[i] >= s.low && v[i] <= s.high) || (s.whole && std::floor(v[i]) != v[i]))
            return std::nullopt;
    }
    if (v[7] < v[6])
        return std::nullopt;
    p.shapeSeed = static_cast<int64_t>(v[0]);
    p.length = static_cast<float>(v[1]);
    p.width = static_cast<float>(v[2]);
    p.distortion = static_cast<float>(v[3]);
    p.offset = static_cast<int64_t>(v[4]);
    p.lift = static_cast<float>(v[5]);
    p.minRadius = static_cast<float>(v[6]);
    p.maxRadius = static_cast<float>(v[7]);
    p.generations = static_cast<int64_t>(v[8]);
    p.elementSize = static_cast<float>(v[9]);
    p.amplitude = static_cast<float>(v[10]);
    p.roughness = static_cast<float>(v[11]);
    p.lacunarity = static_cast<float>(v[12]);
    p.octaves = static_cast<int64_t>(v[13]);
    p.raw = static_cast<int64_t>(v[14]);
    p.noiseSeed = static_cast<int64_t>(v[15]);
    return p;
}

std::array<std::string, SeedParameters::fieldCount> SeedParameters::formattedFields() const {
    return {
        std::to_string(shapeSeed), formatFloat(length),      formatFloat(width),
        formatFloat(distortion),   std::to_string(offset),   formatFloat(lift),
        formatFloat(minRadius),    formatFloat(maxRadius),   std::to_string(generations),
        formatFloat(elementSize),  formatFloat(amplitude),   formatFloat(roughness),
        formatFloat(lacunarity),   std::to_string(octaves),  std::to_string(raw),
        std::to_string(noiseSeed),
    };
}

std::string SeedParameters::toKey() const {
    auto fields = formattedFields();
    auto def = defaults(seed).formattedFields();
    if (fields == def)
        return std::to_string(seed);
    std::string out = std::to_string(seed);
    for (const auto &f : fields) {
        out.push_back(',');
        out += f;
    }
    return out;
}

bool SeedParameters::shapeEquals(const SeedParameters &other) const {
    return shapeSeed == other.shapeSeed && length == other.length && width == other.width &&
           distortion == other.distortion && offset == other.offset && lift == other.lift &&
           minRadius == other.minRadius && maxRadius == other.maxRadius &&
           generations == other.generations;
}

std::vector<std::string> SeedParameters::shapeArgs() const {
    auto f = formattedFields();
    return std::vector<std::string>(f.begin(), f.begin() + 9);
}

std::vector<std::string> SeedParameters::mountainArgs() const {
    auto f = formattedFields();
    return std::vector<std::string>(f.begin() + 9, f.begin() + 15);
}

std::string SeedParameters::shapeFileName() const {
    return "shape" + std::to_string(generations) + ".points";
}

} // namespace cloud
