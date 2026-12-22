#pragma once

#import <Metal/Metal.h>
#include <mutex>

namespace cloud::capture {

// Keep one entry per operation in Xcode even as graph stages and panes are
// replaced. Queue scopes exclude unrelated work from the other windows.
struct Stage {
    id<MTLCommandQueue> queue;
    id<MTLCaptureScope> scope;
    std::mutex mutex;

    Stage(id<MTLDevice> device, NSString *name)
        : queue(device ? [device newCommandQueue] : nil),
          scope(queue ? [[MTLCaptureManager sharedCaptureManager] newCaptureScopeWithCommandQueue:queue] : nil) {
        if (queue)
            queue.label = name;
        if (scope)
            scope.label = name;
    }
};

struct Scopes {
    id<MTLDevice> device;
    Stage generation;
    Stage preview;
    Stage diffusion;
    Stage tracing;

    static Scopes &instance() {
        static Scopes s;
        return s;
    }

private:
    Scopes()
        : device(MTLCreateSystemDefaultDevice()),
          generation(device, @"Cloud Generation"),
          preview(device, @"Preview Rendering"),
          diffusion(device, @"Diffusion"),
          tracing(device, @"Path Tracing") {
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
