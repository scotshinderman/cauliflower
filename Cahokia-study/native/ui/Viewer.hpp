#pragma once
#import <Cocoa/Cocoa.h>

@interface Viewer : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate>
- (void)network:(id)sender;
- (void)assembly:(id)sender;
- (void)basic:(id)sender;
- (void)hero:(id)sender;
@end
