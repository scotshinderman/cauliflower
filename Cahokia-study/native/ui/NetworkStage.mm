#import "NetworkStage.hpp"

namespace cahokia_ui {
NSString *resolveStageFile(NSString *name, NSString *source, NSString *studyRoot,
                           NSString *previousRun, BOOL capture, BOOL bodyOutput,
                           NSString **detail) {
    if (!source)
        return nil;
    BOOL native = [source hasPrefix:[studyRoot stringByAppendingString:@"/native/"]] ||
                  [source hasPrefix:[studyRoot stringByAppendingString:@"/sparse/"]];
    NSString *chain = [source stringByAppendingPathComponent:@"corrected-chain/chain"];
    NSString *hero =
        [source stringByAppendingPathComponent:capture ? @"hero/reference" : @"hero/chain"];
    NSDictionary *corrected = @{
        @"cloudadjustdensityprofile1" : @"profile1",
        @"cloudbillowynoise2" : @"billowy2",
        @"cloudbillowynoise3" : @"billowy3",
        @"cloudadjustdensityprofile3" : @"profile3"
    };
    if (corrected[name]) {
        if (capture)
            return [studyRoot
                stringByAppendingPathComponent:[NSString
                                                   stringWithFormat:@"reference/%@.vdb", name]];
        NSString *dir = !native && [corrected[name] isEqual:@"profile1"] ? studyRoot : source;
        return [dir
            stringByAppendingPathComponent:[NSString
                                               stringWithFormat:@"corrected-chain/chain/%@.vdb",
                                                                corrected[name]]];
    }
    if ([name isEqual:@"vdbfromparticles1"]) {
        if (capture)
            return [studyRoot.stringByDeletingLastPathComponent
                stringByAppendingPathComponent:@"Basic/reference.vdb"];
        if (detail)
            *detail = native ? @"Independent spheres · Native Mountain and OpenVDB"
                             : @"Particle replay · Cached shape samples";
        return [(native ? chain : previousRun) stringByAppendingPathComponent:@"density.vdb"];
    }
    if ([name isEqual:@"cloudclip5"]) {
        if (native) {
            if (detail)
                *detail = @"Native clip · Keep density above world Y = 0.4";
            return [chain stringByAppendingPathComponent:@"clip5.vdb"];
        }
        if (detail)
            *detail = @"Houdini density · Shared input to the corrected chain";
        return [studyRoot stringByAppendingPathComponent:@"reference/cloudclip5.vdb"];
    }
    if ([name isEqual:@"vdbfrompolygons2"]) {
        if (native) {
            if (detail)
                *detail = @"Native wind surface · Signed distance rendered as solid interior";
            return [hero stringByAppendingPathComponent:@"vdbfrompolygons2.vdb"];
        }
        if (detail)
            *detail = @"Houdini surface · Signed distance rendered as solid interior";
        return [studyRoot stringByAppendingPathComponent:@"hero/reference/vdbfrompolygons2.vdb"];
    }
    if ([name isEqual:@"cloudclip2"] && bodyOutput)
        name = @"body";
    if (!capture && [name isEqual:@"vdbactivate4"]) {
        if (detail)
            *detail = @"Lower band · Activation adds empty voxels around this density";
        name = @"cloudclip2";
    }
    if ([name isEqual:@"convertvdb6"]) {
        if (detail)
            *detail = @"Mesh node · Showing input density before polygon conversion";
        name = @"cloudclip1";
    }
    if ([name isEqual:@"blast1"])
        name = @"cloudclip1";
    if ([@[ @"blast2", @"convertvdb1", @"volumeslice4" ] containsObject:name])
        name = @"vdbcombine4";
    if ([@[ @"volumeambientocclusion1", @"HERO_CLOUD_AMBIEND_OCCLUSION" ] containsObject:name]) {
        if (detail)
            *detail = @"Input density only · No ambient occlusion grid saved";
        name = @"HERO_CLOUD";
    }
    if ([@[ @"volumeblur", @"convertvdb2" ] containsObject:name]) {
        if (detail)
            *detail = @"Sharpened density · Shared with HERO_CLOUD";
        name = @"HERO_CLOUD";
    }
    if ([name isEqual:@"cloud_multiscatter"] || [name isEqual:@"cloud_occlusion"]) {
        if (detail)
            *detail = @"Lighting setup · No SOP volume output";
        return nil;
    }
    return [hero stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"vdb"]];
}
} // namespace cahokia_ui
