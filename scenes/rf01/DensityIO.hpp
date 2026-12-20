#pragma once
#import <Foundation/Foundation.h>
#include <stdexcept>
#ifdef RF01_VDB
#include "DensityVDB.hpp"
#endif
inline NSData *readDensity(NSString *path) {
    if ([path.pathExtension isEqual:@"lzfse"])
        return [[NSData dataWithContentsOfFile:path] decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZFSE error:nil];
    if (![path.pathExtension isEqual:@"vdb"])
        return [NSData dataWithContentsOfFile:path];
#ifdef RF01_VDB
    auto data = density::read(path.fileSystemRepresentation);
    return [NSData dataWithBytes:data.data() length:data.size() * sizeof(float)];
#else
    throw std::runtime_error("Rebuild RF01 with OpenVDB to read .vdb frames.");
#endif
}
