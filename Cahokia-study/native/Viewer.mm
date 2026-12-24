#import "Viewer.hpp"
#import "BasicWindow.hpp"
#import "HeroWindow.hpp"
#import "Network.hpp"

// Opens the windows. They share one serial queue, so only one renders at a time.
@implementation Viewer {
    BasicWindow *_basic;
    NetworkWindow *_network;
    HeroWindow *_hero;
    dispatch_queue_t _queue;
    dispatch_source_t _pressure;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    _queue = dispatch_queue_create("cloud.preview", DISPATCH_QUEUE_SERIAL);
    // Release idle working sets on OS pressure.
    __weak Viewer *weak = self;
    _pressure = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
                                       DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL,
                                       dispatch_get_main_queue());
    dispatch_source_set_event_handler(_pressure, ^{
      Viewer *strong = weak;
      if (strong)
          [strong->_network purgeStages];
    });
    dispatch_resume(_pressure);
    if (getenv("CAHOKIA_HERO_TEST") ||
        [NSProcessInfo.processInfo.arguments containsObject:@"--hero"])
        [self hero:nil];
    else if (getenv("CAHOKIA_BASIC_TEST") || getenv("CAHOKIA_BASIC"))
        [self basic:nil];
    else
        [self network:nil];
}
- (void)hero:(id)sender {
    if (!_hero)
        _hero = [[HeroWindow alloc] initWithQueue:_queue];
    [_network purgeStages];
    [_hero showPath:_network.heroPath];
}
- (void)network:(id)sender {
    if (!_network)
        _network = [[NetworkWindow alloc] initWithQueue:_queue];
    [_network purgeStages];
    [_network show];
}
- (void)basic:(id)sender {
    if (!_basic)
        _basic = [[BasicWindow alloc] initWithQueue:_queue];
    [_network purgeStages];
    [_basic show];
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
    return [_network cancelBeforeQuit] ? NSTerminateLater : NSTerminateNow;
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app {
    return YES;
}
@end
