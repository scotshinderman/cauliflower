#import <Cocoa/Cocoa.h>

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
- (void)purgeStages;
- (void)reset:(id)sender;
- (void)moveX:(CGFloat)x y:(CGFloat)y pan:(BOOL)pan;
- (void)zoom:(CGFloat)factor;
@end
