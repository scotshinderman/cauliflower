#import "Viewer.hpp"
#include "CommandLine.hpp"
#include "MetalCapture.hpp"
#include <cstring>

int main(int argc, char **argv) {
    if (argc > 1 && (argv[1][0] != '-' || std::strcmp(argv[1], "--help") == 0))
        return cahokiaCommandLine(argc, argv);
    @autoreleasepool {
        [NSApplication sharedApplication];
        cloud::capture::scopes(); // Register before the first graph or preview request.
        [NSApp setActivationPolicy:
                   (getenv("CAHOKIA_HERO_TEST") || getenv("CAHOKIA_SMOKE") ||
                    getenv("CAHOKIA_BASIC_TEST") || getenv("CAHOKIA_NETWORK_TEST"))
                       ? NSApplicationActivationPolicyAccessory
                       : NSApplicationActivationPolicyRegular];
        static Viewer *delegate;
        delegate = [Viewer new];
        NSApp.delegate = delegate;
        NSMenu *menu = [NSMenu new];
        NSMenu *app = [NSMenu new];
        [app addItemWithTitle:@"Billowy Network…" action:@selector(network:) keyEquivalent:@"n"]
            .target = delegate;
        [app addItemWithTitle:@"Cloud Assembly…" action:@selector(assembly:) keyEquivalent:@"1"]
            .target = delegate;
        [app addItemWithTitle:@"Basic HIP Comparison…" action:@selector(basic:) keyEquivalent:@"2"]
            .target = delegate;
        [app addItemWithTitle:@"Hero Cloud…" action:@selector(hero:) keyEquivalent:@"3"]
            .target = delegate;
        [app addItemWithTitle:@"Quit Cahokia" action:@selector(terminate:) keyEquivalent:@"q"];
        [menu addItemWithTitle:@"" action:nil keyEquivalent:@""].submenu = app;
        NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
        [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
        [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
        [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
        [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
        [menu addItemWithTitle:@"Edit" action:nil keyEquivalent:@""].submenu = edit;
        NSApp.mainMenu = menu;
        [NSApp run];
    }
}
