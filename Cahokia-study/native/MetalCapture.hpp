#pragma once

#import <Metal/Metal.h>
#include <mutex>
#include <stdexcept>

namespace cloud::capture {

// Keep one entry per operation in Xcode even as graph stages and panes are
// replaced. Queue scopes exclude unrelated work from the other windows.

struct Stage
{
    id<MTLCommandQueue> queue;
    id<MTLCaptureScope> scope;

    // FIXME: bad design.
    std::mutex mutex;

    Stage(id<MTLDevice> device, NSString *name)
    {
        queue = [device newCommandQueue];
        if (!queue)
            throw std::runtime_error("No Metal compute device");
        queue.label = name;
        scope = [[MTLCaptureManager sharedCaptureManager] newCaptureScopeWithCommandQueue:queue];
        scope.label = name;
    }
};

struct Scopes
{
    id<MTLDevice> device;
    Stage generation;
    Stage preview;
    Stage diffusion;
    Stage tracing;

    static Scopes& instance() {
        static Scopes s;
        return s;
    }

private:

    static id<MTLDevice> requireDevice()
    {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (!device)
            throw std::runtime_error("No Metal device");
        return device;
    }

    Scopes() : Scopes(requireDevice()) {}

    // Every member is built from the parameter, never from another member.
    explicit Scopes(id<MTLDevice> gpu)
        : device(gpu),
          generation(gpu, @"Cloud Generation"),
          preview(gpu, @"Preview Rendering"),
          diffusion(gpu, @"Diffusion"),
          tracing(gpu, @"Path Tracing")
    {
        [MTLCaptureManager sharedCaptureManager].defaultCaptureScope = preview.scope;
    }
};


// Two windows can request the same operation concurrently. Pair begin/end
// even on cancellation or an exception, and release before publishing to UI.
class Region {
    std::lock_guard<std::mutex> lock;
    id<MTLCaptureScope> scope;

  public:
    explicit Region(Stage &stage) : lock(stage.mutex), scope(stage.scope) { [scope beginScope]; }
    ~Region() { [scope endScope]; }
};

} // namespace cloud::capture
