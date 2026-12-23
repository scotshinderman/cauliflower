#import <Cocoa/Cocoa.h>
#include "Animate.hpp"

@interface HeroWindow : NSObject <NSWindowDelegate>
- (instancetype)initWithQueue:(dispatch_queue_t)queue;
- (void)showPath:(NSString *)path;
@end

// One camera and one resident Metal texture per preview, independent of SOP selection.
@interface HeroPreview : NSObject
@property(nonatomic, readonly) NSImageView *canvas;
@property(nonatomic, copy) void (^completed)(NSBitmapImageRep *, NSArray *, NSString *);
@property(nonatomic, copy) void (^failed)(NSString *);
- (instancetype)initWithQueue:(dispatch_queue_t)queue
                       status:(NSTextField *)status
                      testing:(BOOL)testing;
// The follower owns its volume and slice, but shares the leader's camera.
- (void)linkCameraTo:(HeroPreview *)follower;
- (void)display:(NSString *)path slice:(BOOL)slice;
- (NSView *)traceControls;
- (void)setTraceSamples:(unsigned)samples;
- (void)stop;
// The current camera, sun, exposure and trace setting, for a movie.
- (cloud::Animation)shot;
// Write a cloud for the simulator into an existing folder, on the render queue.
// Stage caches are released to make room. Reports nil or an error on the main queue.
- (void)writeForm:(NSString *)path to:(NSString *)folder then:(void (^)(NSString *error))done;
- (void)purgeStages;
- (void)reset:(id)sender;
- (void)moveX:(CGFloat)x y:(CGFloat)y pan:(BOOL)pan;
- (void)zoom:(CGFloat)factor;
@end
