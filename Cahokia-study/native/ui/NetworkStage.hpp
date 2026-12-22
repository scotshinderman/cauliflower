#pragma once
#import <Foundation/Foundation.h>

namespace cahokia_ui {
NSString *resolveStageFile(NSString *name, NSString *source, NSString *studyRoot,
                           NSString *previousRun, BOOL capture, BOOL bodyOutput,
                           NSString **detail);
} // namespace cahokia_ui
