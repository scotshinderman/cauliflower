#include "ResourcePaths.hpp"
#import <Foundation/Foundation.h>
#include <cstdlib>
#include <filesystem>
#include <mach-o/dyld.h>

namespace cloud {
namespace {
namespace fs = std::filesystem;

std::string executableDir() {
    uint32_t size = 0;
    _NSGetExecutablePath(nullptr, &size);
    std::string buf(size, '\0');
    if (_NSGetExecutablePath(buf.data(), &size) != 0)
        return {};
    return fs::path(buf.c_str()).parent_path().string();
}
} // namespace

std::string resourceDirectory() {
    if (const char *env = std::getenv("CAHOKIA_RESOURCE_DIR"); env && *env)
        if (fs::exists(env))
            return env;
    if (NSString *bundleRes = NSBundle.mainBundle.resourcePath) {
        std::string p = bundleRes.fileSystemRepresentation;
        if (fs::exists(fs::path(p) / "default.metallib") ||
            fs::exists(fs::path(p) / "assembly.txt"))
            return p;
    }
    if (std::string exe = executableDir(); !exe.empty()) {
        fs::path bundle = fs::path(exe).parent_path() / "Resources";
        if (fs::exists(bundle))
            return bundle.string();
    }
#ifdef CAHOKIA_DIR
    if (fs::exists(CAHOKIA_DIR))
        return CAHOKIA_DIR;
#endif
    return {};
}

std::string resourcePath(const std::string &filename) {
    std::string dir = resourceDirectory();
    if (!dir.empty()) {
        fs::path p = fs::path(dir) / filename;
        if (fs::exists(p))
            return p.string();
    }
#ifdef CAHOKIA_DIR
    fs::path fallback = fs::path(CAHOKIA_DIR) / filename;
    if (fs::exists(fallback))
        return fallback.string();
#endif
    return filename;
}
} // namespace cloud
