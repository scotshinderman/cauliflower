#ifdef RF01_VDB
#include "Checkpoint.hpp"
#include "Commands.hpp"
#include <atomic>
#include <cstdio>
#include <stdexcept>
// Re-run the original adaptive solver, capturing vel on its existing 30 s
// diagnostics clock. Hold the initial frame relative to the restored state.
int commandResample(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 4) {
            fprintf(stderr, "RF01 resample START.rf01 END_MINUTE NEW_DIR\n");
            return 2;
        }
        try {
            auto c = rfio::inspect(@(argv[1]));
            c.minutes = atoi(argv[2]);
            if (c.resume % 30 || c.end() <= c.resume || c.minutes>1440)
                throw std::runtime_error("Expected a checkpoint on the 30 s clock and a later end minute");
            c.directory = @(argv[3]);
            c.disk = c.sparse = true;
            c.fields = Velocity;
            c.first = c.resume;
            c.interval = 30;
            c.checkpoint = 300;
            std::atomic<bool> stop{false};
            live(c, [](NSData *,int t,id){
                printf("Recorded t=%d\n", t);
                fflush(stdout);
                return true;
            }, [](float){}, &stop);
        } catch (const std::exception &e) {
            fprintf(stderr,"%s\n",e.what());
            return 1;
        }
    }
    return 0;
}
#endif
