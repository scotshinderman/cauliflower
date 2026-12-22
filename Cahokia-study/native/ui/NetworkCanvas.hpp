#pragma once
#import <Cocoa/Cocoa.h>

@interface NetworkCanvas : NSView
@property(nonatomic, copy) NSArray<NSDictionary *> *nodes;
@property(nonatomic, copy) void (^choose)(NSInteger);
@property(nonatomic) NSInteger selected;
@property(nonatomic) BOOL disney;
@property(nonatomic, copy) void (^showDisney)(void);
- (void)fit;
@end
