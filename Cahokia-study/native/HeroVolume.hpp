#pragma once
#include "Cloud.hpp"
namespace cloud {
// Common world-space framing of the padded Basic Billowy branches.
using GridInfo = std::vector<std::pair<std::string, std::string>>;
Volume heroVolume(const std::string &path, GridInfo *info = nullptr);
} // namespace cloud
