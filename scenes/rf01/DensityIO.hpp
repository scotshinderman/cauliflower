#pragma once
#import <Foundation/Foundation.h>
// Raw float32 density from a raw, .lzfse or .vdb file.
NSData *readDensity(NSString *path);
