#include "MetalCapture.hpp"
#include <stdexcept>

namespace cloud::capture {

Stage::Stage(id<MTLDevice> device, NSString *name)
{
    queue = [device newCommandQueue];
    if (!queue)
        throw std::runtime_error("No Metal compute device");
    queue.label = name;
    scope = [[MTLCaptureManager sharedCaptureManager] newCaptureScopeWithCommandQueue:queue];
    scope.label = name;
}

Scopes& Scopes::instance() {
    static Scopes s;
    return s;
}

static id<MTLDevice> requireDevice()
{
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (!device)
        throw std::runtime_error("No Metal device");
    return device;
}

Scopes::Scopes() : Scopes(requireDevice()) {}

// Every member is built from the parameter, never from another member.
Scopes::Scopes(id<MTLDevice> gpu)
    : device(gpu),
      generation(gpu, @"Cloud Generation"),
      preview(gpu, @"Preview Rendering"),
      diffusion(gpu, @"Diffusion"),
      tracing(gpu, @"Path Tracing")
{
    [MTLCaptureManager sharedCaptureManager].defaultCaptureScope = preview.scope;
}

Region::Region(Stage &stage) : lock(stage.mutex), scope(stage.scope) { [scope beginScope]; }
Region::~Region() { [scope endScope]; }

} // namespace cloud::capture
