#pragma once

#import <Metal/Metal.h>
#include <mutex>

namespace cloud::capture {

// Keep one entry per operation in Xcode even as graph stages and panes are
// replaced. Queue scopes exclude unrelated work from the other windows.

struct Stage
{
    id<MTLCommandQueue> queue;
    id<MTLCaptureScope> scope;

    // FIXME: bad design.
    std::mutex mutex;

    Stage(id<MTLDevice> device, NSString *name);
};

struct Scopes
{
    id<MTLDevice> device;
    Stage generation;
    Stage preview;
    Stage diffusion;
    Stage tracing;

    static Scopes& instance();

private:
    Scopes();
    explicit Scopes(id<MTLDevice> gpu);
};


// Two windows can request the same operation concurrently. Pair begin/end
// even on cancellation or an exception, and release before publishing to UI.
class Region {
    std::lock_guard<std::mutex> lock;
    id<MTLCaptureScope> scope;

  public:
    explicit Region(Stage &stage);
    ~Region();
};

} // namespace cloud::capture
