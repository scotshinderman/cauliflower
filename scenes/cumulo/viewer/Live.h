#import <Foundation/Foundation.h>

// Called serially off the main thread. Returns a PNG data URL or an error message.
#ifdef __cplusplus
extern "C"
#endif
    NSString *_Nonnull renderGuides(float basis, float scale, float amplitude, float warp,
                                    unsigned octaves, unsigned detail);

#ifdef __cplusplus
extern "C"
#endif
    NSString *_Nonnull renderSurface(unsigned generation, float ratio, float coverage, float protrusion,
                                     float blend, float upward, float jitter, float crest, unsigned seed,
                                     float time);
