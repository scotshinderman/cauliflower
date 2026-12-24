#include "Commands.hpp"
#include "Deck.hpp"
#include "DensityIO.hpp"
#include <cmath>
#include <stdexcept>
#include <string>
// Reads .lwc, .vdb or .lzfse density. VIEW is in metres.
int commandRender(int argc, char **argv) {
    @autoreleasepool {
        Arguments args(argc, argv, {"bomex", "filter"});
        const auto &words = args.words;
        const size_t count = words.size();
        if (count != 6 && count != 7 && count != 11)
            throw std::runtime_error("RF01 render INPUT OUTPUT.png WIDTH SAMPLES ELEVATION BOUNCES "
                                     "[VIEW [EYE_X EYE_Y EYE_Z HEADING]] [bomex=1] [filter=1]");
        auto real = [&](int i) { return std::stof(words[i]); };
        NSString *input = @(words[0].c_str());
        DeckSettings o;
        if (args.number("bomex", 0) || [input.pathExtension isEqual:@"lzfse"])
            o.tradeWindView();
        NSString *meta=[input.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"run.json"];
        NSData *data=[NSData dataWithContentsOfFile:meta];
        id info=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if([info isKindOfClass:NSDictionary.class] && [info[@"case"] isEqual:@"BOMEX"]){
            o.tradeWindView();
            o.compact = fabs([info[@"dx_m"] doubleValue]*[info[@"width"] intValue]-3200)<.1;
        }
        if (count == 11) {
            o.eyeX = real(7);
            o.eyeY = real(8);
            o.eyeZ = real(9);
            o.heading = real(10);
        }
        o.width = std::stoi(words[2]);
        o.samples = std::stoi(words[3]);
        o.down = real(4);
        o.bounces = std::stoi(words[5]);
        o.span = count > 6 ? real(6) : (o.bomex ? o.span : 2880.f);
        o.filter = args.number("filter", 0);
        NSData *density = readDensity(input);
        DeckRenderer renderer;
        auto bmp = renderer.render(density, density.length == 96 * 96 * 300 * 4 ? 96 : 192, o);
        if (![[bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                writeToFile:@(words[1].c_str())
                 atomically:YES])
            throw std::runtime_error("Cannot write " + words[1]);
        return 0;
    }
}
