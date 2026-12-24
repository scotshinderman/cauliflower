#pragma once
#import <Foundation/Foundation.h>
// Records, restarts and compares short runs in an existing folder. Runs inside
// the actual app bundle so both grids use their packaged Metal library.
void testRecording(NSString *root);
