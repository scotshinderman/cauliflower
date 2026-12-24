// The RF01 app is also its command line. Without a command it opens the window.
#include "Commands.hpp"
#import <Foundation/Foundation.h>
#include <cstdio>
#include <cstring>

struct Command {
    const char *name;
    int (*run)(int, char **);
    const char *usage;
};
static constexpr Command commands[] = {
    {"view", commandView,
     "[BATCH | FIRST.bin [SECOND.bin]] [reference=DIR] [deck=DIR] [volumes=DIR]   Open the window"},
    {"plots", commandPlots, "FIRST.bin DIR [SECOND.bin MODE [REFERENCE]]   Save the plots as PNG"},
    {"solve", commandSolve,
     "[SECONDS OUTPUT.bin] [cells=192] [inversion=1] [profiles=CSV] [volumes=DIR]   Run RF01"},
    {"bomex", commandBomex, "[MINUTES NEW_DIR] [checkpoint=FILE] [calm=1]   Run BOMEX"},
    {"clouds", commandClouds, "BATCH FIRST_SECOND LAST_SECOND [G_PER_M3]   Label connected clouds"},
    {"render", commandRender,
     "INPUT OUTPUT.png WIDTH SAMPLES ELEVATION BOUNCES [VIEW [EYE_X EYE_Y EYE_Z HEADING]] [bomex=1] [filter=1]"
     "   Render a density frame"},
#ifdef RF01_PYCLES
    {"weno", commandWeno, "  Compare the face interpolation with PyCLES"},
#endif
#ifdef RF01_VDB
    {"convert", commandConvert, "RUN_DIR NEW_DIR   Convert raw liquid frames to OpenVDB"},
    {"faces", commandFaces, "NEW_DIR START.rf01 END.rf01 [...]   Export velocities from checkpoints"},
    {"resample", commandResample, "START.rf01 END_MINUTE NEW_DIR   Rerun and record velocity"},
#endif
};

int main(int argc, char **argv) {
    @autoreleasepool {
        try {
            // Launch Services passes its own dashed arguments.
            if (argc == 1 || (argv[1][0] == '-' && strcmp(argv[1], "--help")))
                return commandView(1, argv);
            for (const auto &command : commands)
                if (!strcmp(argv[1], command.name))
                    return command.run(argc - 1, argv + 1);
        } catch (const std::exception &e) {
            fprintf(stderr, "%s\n", e.what());
            return 1;
        }
        const bool help = !strcmp(argv[1], "help") || !strcmp(argv[1], "--help");
        FILE *out = help ? stdout : stderr;
        if (!help)
            fprintf(out, "Unknown command %s\n", argv[1]);
        for (const auto &command : commands)
            fprintf(out, "RF01 %s %s\n", command.name, command.usage);
        return help ? 0 : 2;
    }
}
