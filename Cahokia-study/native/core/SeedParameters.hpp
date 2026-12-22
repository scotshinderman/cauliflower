#pragma once
#include <array>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace cloud {

struct SeedFieldSpec {
    const char *label;
    double low;
    double high;
    bool whole;
    const char *customHint;
};

struct SeedParameters {
    uint32_t seed = 42;
    // Cloud Shape Generate (9 parameters)
    int64_t shapeSeed = 1;
    float length = 2.f;
    float width = .25f;
    float distortion = 1.f;
    int64_t offset = 30;
    float lift = 1.f;
    float minRadius = 1.f;
    float maxRadius = 2.f;
    int64_t generations = 3;
    // Mountain (7 parameters)
    float elementSize = 7.f;
    float amplitude = 3.f;
    float roughness = .4f;
    float lacunarity = 2.01234f;
    int64_t octaves = 8;
    int64_t raw = 0;
    int64_t noiseSeed = -1;

    static constexpr size_t fieldCount = 16;
    static const std::array<SeedFieldSpec, fieldCount> &specs();
    static SeedParameters defaults(uint32_t seed = 42);
    static std::optional<SeedParameters> parseKey(std::string_view key);

    std::string toKey() const;
    bool shapeEquals(const SeedParameters &other) const;
    std::vector<std::string> shapeArgs() const;
    std::vector<std::string> mountainArgs() const;
    std::array<std::string, fieldCount> formattedFields() const;
    std::string shapeFileName() const;
};

} // namespace cloud
