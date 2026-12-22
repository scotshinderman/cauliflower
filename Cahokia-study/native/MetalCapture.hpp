#pragma once

#import <Metal/Metal.h>
#include <mutex>

namespace cloud::capture {

// Keep one entry per operation in Xcode even as graph stages and panes are
// replaced. Queue scopes exclude unrelated work from the other windows.

struct Stage
{
    id<MTLCommandQueue> queue = nil;
    id<MTLCaptureScope> scope = nil;

    // FIXME: bad design.
    std::mutex mutex;

    void init(id<MTLDevice> device, NSString *name)
    {
        queue = [device newCommandQueue];
        queue.label = name;
        scope = [[MTLCaptureManager sharedCaptureManager] newCaptureScopeWithCommandQueue:queue];
        scope.label = name;
        
        assert( queue != nil );
    }    
};

struct Scopes
{
    id<MTLDevice> device = nil;
    Stage generation;
    Stage preview;
    Stage diffusion;
    Stage tracing;

    static Scopes& instance() {
        static Scopes s;
        return s;
    }

private:
    
    Scopes()
    {
        device = MTLCreateSystemDefaultDevice();
        
        generation.init(device, @"Cloud Generation");
        preview.init(device, @"Preview Rendering");
        diffusion.init(device, @"Diffusion");
        tracing.init(device, @"Path Tracing");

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
