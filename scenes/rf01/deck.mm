#include "Deck.hpp"
#include "DensityIO.hpp"
#include <stdexcept>
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 7) {
            fprintf(stderr, "deck INPUT.lwc|INPUT.vdb|INPUT.lzfse OUTPUT.png WIDTH SAMPLES ELEVATION MAX_BOUNCES [VIEW_METRES [EYE_X EYE_Y EYE_Z HEADING]]\n");
            return 2;
        }
        DeckSettings o;
        if (getenv("BOMEX") || [@(argv[1]).pathExtension isEqual:@"lzfse"])
            o.tradeWindView();
        NSString *meta=[[@(argv[1]) stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"run.json"];
        NSData *data=[NSData dataWithContentsOfFile:meta];
        id info=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if([info isKindOfClass:NSDictionary.class] && [info[@"case"] isEqual:@"BOMEX"]){
            o.tradeWindView();
            o.compact = fabs([info[@"dx_m"] doubleValue]*[info[@"width"] intValue]-3200)<.1;
        }
        if(argc==12){
            o.eyeX=atof(argv[8]); o.eyeY=atof(argv[9]); o.eyeZ=atof(argv[10]); o.heading=atof(argv[11]);
        }else if(argc>8) return 2;
        o.width = atoi(argv[3]);
        o.samples = atoi(argv[4]);
        o.down = atof(argv[5]);
        o.bounces = atoi(argv[6]);
        o.span = argc > 7 ? atof(argv[7]) : (o.bomex ? o.span : 2880.f);
        o.filter = getenv("RF_FILTER") != nullptr;
        try {
            NSData *data = readDensity(@(argv[1]));
            DeckRenderer renderer(@"deck.metal");
            auto bmp = renderer.render(data, data.length == 96 * 96 * 300 * 4 ? 96 : 192, o);
            if (![[bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(argv[2])
                                                                                         atomically:YES])
                return 6;
        } catch (const std::exception &e) {
            fprintf(stderr, "%s\n", e.what());
            return 1;
        }
    }
}
