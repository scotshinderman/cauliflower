#import "Graph.hpp"
@interface GraphCanvas : NSView
@property(nonatomic) int selected;
@property(nonatomic, copy) void (^choose)(int);
@property(nonatomic, copy) void (^toggle)(int);
- (void)update:(const cloud::Recipe &)recipe;
- (void)fit;
- (NSPoint)centerOfNode:(int)n;
@end
