#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#import <simd/simd.h>

typedef struct {
    vector_float2 res;
    float dens;
    float bump;
    vector_float4 cam;
    vector_float4 sun;
} CloudUniforms;

@interface CloudRenderer : NSObject <MTKViewDelegate>
- (nullable instancetype)initWithDevice:(id<MTLDevice>)device
                              shaderURL:(NSURL *)shaderURL
                                  error:(NSError **)error;
@end

@implementation CloudRenderer {
    id<MTLCommandQueue> _commandQueue;
    id<MTLComputePipelineState> _pipeline;
}

- (nullable instancetype)initWithDevice:(id<MTLDevice>)device
                                  error:(NSError **)error
{
    self = [super init];
    if (!self) {
        return nil;
    }

    id<MTLLibrary> library = [device newDefaultLibrary];
    
    //    NSString *source = [NSString stringWithContentsOfURL:shaderURL
    //                                                 encoding:NSUTF8StringEncoding
    //                                                    error:error];
    //    if (!source) {
    //        return nil;
    //    }
    //
    //    id<MTLLibrary> library = [device newLibraryWithSource:source
    //                                                   options:nil
    //                                                     error:error];
    //    if (!library) {
    //        return nil;
    // }

    id<MTLFunction> function = [library newFunctionWithName:@"congestus"];
    if (!function) {
        if (error) {
            *error = [NSError errorWithDomain:@"CongestusCloudTest"
                                         code:1
                                     userInfo:@{
                NSLocalizedDescriptionKey:
                    @"The Metal library does not contain a 'congestus' kernel."
            }];
        }
        return nil;
    }

    _pipeline = [device newComputePipelineStateWithFunction:function error:error];
    if (!_pipeline) {
        return nil;
    }

    _commandQueue = [device newCommandQueue];
    if (!_commandQueue) {
        if (error) {
            *error = [NSError errorWithDomain:@"CongestusCloudTest"
                                         code:2
                                     userInfo:@{
                NSLocalizedDescriptionKey: @"Could not create a Metal command queue."
            }];
        }
        return nil;
    }
    return self;
}

- (void)drawInMTKView:(MTKView *)view
{
    id<CAMetalDrawable> drawable = view.currentDrawable;
    id<MTLCommandBuffer> commandBuffer = [_commandQueue commandBuffer];
    if (!drawable || !commandBuffer) {
        return;
    }
    
    CFTimeInterval t = CACurrentMediaTime();
    t = fmod(t, 15.0);
    
    CloudUniforms uniforms = {
        .res = { (float)drawable.texture.width, (float)drawable.texture.height },
        .dens = 14.0f,
        .bump = 0.34f,
        .cam = { 0.6f, 0.08f, 3.4f, 0.0f },
        .sun = { 0.7544f, 0.6428f, -0.2736f, 5.0f }
    };

    id<MTLComputeCommandEncoder> encoder = [commandBuffer computeCommandEncoder];
    if (!encoder) {
        return;
    }

    [encoder setComputePipelineState:_pipeline];
    [encoder setTexture:drawable.texture atIndex:0];
    [encoder setBytes:&uniforms length:sizeof(uniforms) atIndex:0];

    const NSUInteger tile = 8;
    MTLSize threadsPerGroup = MTLSizeMake(tile, tile, 1);
    MTLSize threadGroups = MTLSizeMake(
        (drawable.texture.width + tile - 1) / tile,
        (drawable.texture.height + tile - 1) / tile,
        1);
    [encoder dispatchThreadgroups:threadGroups
             threadsPerThreadgroup:threadsPerGroup];
    [encoder endEncoding];

    [commandBuffer presentDrawable:drawable];
    [commandBuffer commit];
}

- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size
{
}

@end

@interface AppDelegate : NSObject <NSApplicationDelegate>
@end

@implementation AppDelegate {
    NSWindow *_window;
    CloudRenderer *_renderer;
}


- (void)applicationDidFinishLaunching2:(NSNotification *)notification {
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 400)
                                          styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.title = @"Test Window";
    NSView *v = [[NSView alloc] initWithFrame:_window.contentView.bounds];
    v.wantsLayer = YES;
    v.layer.backgroundColor = NSColor.systemBlueColor.CGColor;
    _window.contentView = v;
    [_window center];
    [_window makeKeyAndOrderFront:nil];
    
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    if (@available(macOS 14.0, *)) {
        [NSApp activate];
    }
    [NSApp activateIgnoringOtherApps:YES];
}


- (void)applicationDidFinishLaunching : (NSNotification *)notification
{
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (!device) {
        [self showError:@"This Mac does not have a supported Metal device."];
        [NSApp terminate:nil];
        return;
    }

    NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
    NSURL *shaderURL;
    if (arguments.count > 1) {
        shaderURL = [NSURL fileURLWithPath:arguments[1]];
    } else {
        NSString *executable = arguments.firstObject;
        NSString *directory = executable.stringByDeletingLastPathComponent;
        shaderURL = [NSURL fileURLWithPath:
            [directory stringByAppendingPathComponent:@"Congestus_Cloud.metal"]];
    }

    NSError *error = nil;
    _renderer = [[CloudRenderer alloc] initWithDevice:device
                                            //shaderURL:shaderURL
                                                error:&error];
    if (!_renderer) {
        [self showError:error.localizedDescription ?: @"Could not initialize the Metal renderer."];
        [NSApp terminate:nil];
        return;
    }

    MTKView *view = [[MTKView alloc] initWithFrame:NSMakeRect(0, 0, 960, 640)
                                            device:device];
    view.delegate = _renderer;
    view.colorPixelFormat = MTLPixelFormatBGRA8Unorm;
    view.framebufferOnly = NO;
    view.paused = NO;
    view.enableSetNeedsDisplay = NO;
    view.preferredFramesPerSecond = 30;

    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 960, 640)
                                          styleMask:NSWindowStyleMaskTitled |
                                                    NSWindowStyleMaskClosable |
                                                    NSWindowStyleMaskMiniaturizable |
                                                    NSWindowStyleMaskResizable
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.title = @"Congestus Cloud — Metal Compute";
    _window.contentView = view;
    [_window center];
    [_window makeKeyAndOrderFront:nil];

    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp activateIgnoringOtherApps:YES];
}

- (void)showError:(NSString *)message
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Congestus Cloud could not start";
    alert.informativeText = message;
    [alert runModal];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender
{
    return YES;
}

@end

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        NSApplication *application = NSApplication.sharedApplication;
        AppDelegate *delegate = [[AppDelegate alloc] init];
        application.delegate = delegate;
        [application run];
    }
    return 0;
}
