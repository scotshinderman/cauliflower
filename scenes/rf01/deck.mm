#include "Deck.hpp"
#include <stdexcept>
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 7) {
            fprintf(stderr, "deck INPUT.lwc OUTPUT.png WIDTH SAMPLES ELEVATION MAX_BOUNCES [VIEW_METRES]\n");
            return 2;
        }
        DeckSettings o;
        o.width = atoi(argv[3]);
        o.samples = atoi(argv[4]);
        o.down = atof(argv[5]);
        o.bounces = atoi(argv[6]);
        o.span = argc > 7 ? atof(argv[7]) : 2880.f;
        o.filter = getenv("RF_FILTER") != nullptr;
        if (getenv("RF_FINITE")) {
            o.finite = true;
            o.centerHeight = atof(getenv("RF_FINITE"));
        }
        try {
            NSData *data = [NSData dataWithContentsOfFile:@(argv[1])];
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
