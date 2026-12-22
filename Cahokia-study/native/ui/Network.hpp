#import <Cocoa/Cocoa.h>
@interface NetworkWindow : NSObject <NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate>
- (instancetype)initWithQueue:(dispatch_queue_t)queue;
- (void)show;
- (void)purgeStages;
- (NSString *)heroPath;
- (BOOL)cancelBeforeQuit;
@end
