#pragma once
#include "Cloud.hpp"
namespace network {
struct Result {
    cloud::Image shaded, slice;
    std::vector<std::pair<std::string, std::string>> attributes;
};
Result render(const std::string &path, bool disney, cloud::Renderer &gpu,
              const std::string &exportDir = {});
} // namespace network
