#import <Cocoa/Cocoa.h>
@interface BasicWindow : NSObject <NSWindowDelegate>
- (instancetype)initWithQueue:(dispatch_queue_t)queue;
- (void)show;
@end
