#pragma once
#import <Metal/Metal.h>
#include "Cloud.hpp"
#include "HeroVolume.hpp"
namespace cloud {
// Immutable GPU snapshot shared by the two graph panes on their serial queue.
struct SparseBinding {
    id<MTLLibrary> library;
    id<MTLBuffer> pages;
    id<MTLTexture> atlas;
    unsigned blocks;
};
struct SparseGraph;
struct SparseCache {
    std::shared_ptr<SparseGraph> current;
};
SparseBinding graphVolume(SparseCache&, const std::string&, GridInfo&, const std::function<bool()>&);

struct SparsePreviewResult {
    Image shaded;
    Image slice;
    double generateSeconds;
    double totalSeconds;
    size_t peakMetalBytes;
    unsigned blocks;
};
SparsePreviewResult renderSparsePreview(const std::string &root);
}
