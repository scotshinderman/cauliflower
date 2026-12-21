#import "HeroWindow.hpp"
#import "Network.hpp"
#import <QuartzCore/QuartzCore.h>
#import "Canvas.hpp"
#import "BasicWindow.hpp"
#import "Preview.hpp"
#include <atomic>
#include <stdexcept>
using namespace graph;

@interface FlippedView:NSView @end
@implementation FlippedView
-(BOOL)isFlipped{return YES;}
-(void)drawRect:(NSRect)rect{
    [[NSColor colorWithSRGBRed:.115 green:.13 blue:.16 alpha:1] setFill];
    NSRectFill(rect);
}
@end
namespace {
NSString* downloads(){ return [@"~/Downloads" stringByExpandingTildeInPath]; }
NSString* resources(){ return NSBundle.mainBundle.resourcePath; }
NSBitmapImageRep* bitmap(const Image& image){
    auto data=image.rgb();
    auto rep=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil pixelsWide:image.width pixelsHigh:image.height
        bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
        bytesPerRow:image.width*3 bitsPerPixel:24];
    if(!rep)throw std::runtime_error("Cannot allocate display bitmap");
    memcpy(rep.bitmapData,data.data(),data.size());
    return rep;
}
NSString* message(const std::exception& e){return [NSString stringWithUTF8String:e.what()];}
}
@interface Viewer:NSObject<NSApplicationDelegate,NSWindowDelegate,NSTextFieldDelegate>
@end
@implementation Viewer {
    BasicWindow* _basic;
    NetworkWindow* _network;
    HeroWindow* _hero;
    NSWindow* _window;
    NSView* _root;
    GraphCanvas* _graph;
    NSTextField *_title,*_status,*_info,*_memory,*_maskLabel,*_timeLabel,*_inspector;
    NSButton *_pin,*_enable,*_full,*_clear,*_export,*_fit,*_motion;
    NSSlider *_mask,*_time,*_depth;
    NSSegmentedControl* _mode;
    NSImageView* _preview;
    NSArray<NSTextField*> *_editors,*_labels;
    NSBitmapImageRep* _image;
    Recipe _defaults,_r;
    dispatch_queue_t _queue;
    dispatch_source_t _pressure;
    std::unique_ptr<Preview> _engine;
    std::atomic_uint64_t _serial;
    int _selected;
    NSURL* _file;
    BOOL _testing;
    int _testStep;
}
-(NSTextField*)label:(NSString*)text size:(int)size{
    auto v=[NSTextField labelWithString:text];
    v.font=[NSFont systemFontOfSize:size weight:size>13?NSFontWeightSemibold:NSFontWeightRegular];
    v.textColor=size>13?NSColor.labelColor:NSColor.secondaryLabelColor;
    v.lineBreakMode=NSLineBreakByTruncatingTail;
    [_root addSubview:v];return v;
}
-(NSButton*)button:(NSString*)name action:(SEL)action x:(int)x width:(int)w{
    auto b=[NSButton buttonWithTitle:name target:self action:action];
    b.frame=NSMakeRect(x,13,w,30);[_root addSubview:b];return b;
}
-(NSButton*)check:(NSString*)name action:(SEL)action{
    auto b=[NSButton checkboxWithTitle:name target:self action:action];
    [_root addSubview:b];return b;
}
-(NSSlider*)slider:(double)max{
    auto s=[NSSlider sliderWithValue:0 minValue:0 maxValue:max target:self action:@selector(changed:)];
    s.continuous=YES;[_root addSubview:s];return s;
}
-(void)applicationDidFinishLaunching:(NSNotification*)note{
    _testing=getenv("CAHOKIA_SMOKE")!=nullptr;
    _queue=dispatch_queue_create("cloud.preview",DISPATCH_QUEUE_SERIAL);
    NSString* vdb=[downloads() stringByAppendingPathComponent:@"wdas_cloud/wdas_cloud_half.vdb"];
    try{
        _defaults=readAssembly([resources() stringByAppendingPathComponent:@"assembly.txt"].fileSystemRepresentation);
        _r=_defaults;
        _engine=std::make_unique<Preview>(resources().fileSystemRepresentation,vdb.fileSystemRepresentation);
    }catch(const std::exception& e){NSLog(@"%@",message(e));exit(1);}
    auto screen=NSScreen.mainScreen.visibleFrame;
    NSRect rect=NSMakeRect(0,0,MIN(1390,screen.size.width-32),MIN(880,screen.size.height-60));
    _window=[[NSWindow alloc] initWithContentRect:rect styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|
         NSWindowStyleMaskResizable|NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    _window.title=@"Cahokia   /   Cloud assembly";
    _window.contentMinSize=NSMakeSize(1060,640);
    _window.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _window.releasedWhenClosed=NO;
    _root=[[FlippedView alloc] initWithFrame:rect];
    _window.contentView=_root;
    _graph=[GraphCanvas new];
    __weak Viewer* weak=self;
    _graph.choose=^(int n){ [weak select:n]; };
    _graph.toggle=^(int n){ [weak toggle:n]; };
    [_root addSubview:_graph];
    [self button:@"Basic HIP…" action:@selector(basic:) x:10 width:108];
    [self button:@"Open…" action:@selector(open:) x:124 width:74];
    [self button:@"Save…" action:@selector(save:) x:197 width:74];
    [self button:@"Reset" action:@selector(reset:) x:270 width:70];
    _fit=[self button:@"Fit" action:@selector(fit:) x:340 width:57];
    _title=[self label:@"" size:16];
    _preview=[NSImageView new];
    _preview.imageScaling=NSImageScaleProportionallyUpOrDown;
    _preview.wantsLayer=YES;
    _preview.layer.backgroundColor=[NSColor colorWithWhite:.075 alpha:1].CGColor;
    [_root addSubview:_preview];
    _mode=[NSSegmentedControl segmentedControlWithLabels:@[@"Shaded",@"Slice",@"Mask"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(changed:)];
    _mode.selectedSegment=0;[_root addSubview:_mode];
    _pin=[self check:@"Pin output" action:@selector(changed:)];
    _pin.toolTip=@"Keep showing the whole cloud as you edit a selected piece.";
    _full=[self check:@"Full quality" action:@selector(changed:)];
    _full.toolTip=@"Use the original 0.48 grid. This takes longer than draft mode.";
    _export=[self button:@"PNG…" action:@selector(export:) x:0 width:75];
    _clear=[self button:@"Release memory" action:@selector(clear:) x:0 width:136];
    _clear.toolTip=@"Release the VDB, cached inputs and Metal textures. The displayed image stays visible.";
    _memory=[self label:@"" size:12];
    _status=[self label:@"" size:12];
    _inspector=[self label:@"" size:15];
    _info=[self label:@"" size:13];
    _info.maximumNumberOfLines=3;
    _info.lineBreakMode=NSLineBreakByWordWrapping;
    _enable=[self check:@"Enabled" action:@selector(changed:)];
    _motion=[self check:@"Crown flow" action:@selector(changed:)];
    _mask=[self slider:1];_time=[self slider:144];_depth=[self slider:1];_depth.doubleValue=.5;
    _depth.toolTip=@"Slice depth, from back to front";
    _maskLabel=[self label:@"" size:12];_timeLabel=[self label:@"" size:12];
    NSMutableArray *ed=[NSMutableArray array],*labels=[NSMutableArray array];
    for(NSString* key in keys()){
        auto f=[NSTextField new];f.font=[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
        f.tag=ed.count;f.delegate=self;[_root addSubview:f];[ed addObject:f];
        [labels addObject:[self label:key size:12]];
    }
    _editors=ed;_labels=labels;
    _window.delegate=self;
    [self layout];
    [_window center];
    if(!_testing && !getenv("CAHOKIA_BASIC_TEST") && (getenv("CAHOKIA_ASSEMBLY") || getenv("CAHOKIA_BASIC"))){
        [_window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
    }else{
        [_graph fit];
    }
    // Release idle working sets on OS pressure, always on the same queue as draws.
    _pressure=dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE,0,
        DISPATCH_MEMORYPRESSURE_WARN|DISPATCH_MEMORYPRESSURE_CRITICAL,dispatch_get_main_queue());
    dispatch_source_set_event_handler(_pressure,^{ [weak pressure]; });
    dispatch_resume(_pressure);
    if(getenv("CAHOKIA_HERO_TEST") || [NSProcessInfo.processInfo.arguments containsObject:@"--hero"]){
        _selected=output;
        [self refresh];
        [self hero:nil];
    }else if(getenv("CAHOKIA_BASIC_TEST") || getenv("CAHOKIA_BASIC")){
        _selected=output;
        [self refresh];
        [self basic:nil];
    }else if(_testing || getenv("CAHOKIA_ASSEMBLY"))[self select:output];
    else{
        _selected=output;
        [self refresh];
        [self network:nil];
    }
}
-(void)hero:(id)sender{
    if(!_hero)_hero=[[HeroWindow alloc] initWithQueue:_queue];
    [self clear:nil];
    [_hero showPath:_network.heroPath];
}
-(void)assembly:(id)sender{
    [_window makeKeyAndOrderFront:nil];
    [self request];
}
-(void)network:(id)sender{
    if(!_network)_network=[[NetworkWindow alloc] initWithQueue:_queue];
    [self clear:nil];
    [_network show];
}
-(void)basic:(id)sender{
    if(!_basic)_basic=[[BasicWindow alloc] initWithQueue:_queue];
    [self clear:nil];
    [_basic show];
}
-(void)windowDidResize:(NSNotification*)n{ [self layout]; }
-(void)layout{
    CGFloat w=_root.bounds.size.width,h=_root.bounds.size.height;
    CGFloat left=std::clamp(w*.35,400.,475.),x=left+16,r=w-x-16,y=h-218;
    _graph.frame=NSMakeRect(10,52,left-16,h-111);
    _fit.frame=NSMakeRect(left-66,13,59,30);
    _clear.frame=NSMakeRect(8,h-40,137,28);
    _memory.frame=NSMakeRect(150,h-37,left-155,35);
    _memory.maximumNumberOfLines=2;
    _memory.lineBreakMode=NSLineBreakByWordWrapping;
    _title.frame=NSMakeRect(x,17,r-489,23);
    _mode.frame=NSMakeRect(w-497,14,182,27);
    _pin.frame=NSMakeRect(w-300,16,103,23);
    _full.frame=NSMakeRect(w-196,16,111,23);
    _export.frame=NSMakeRect(w-83,12,75,31);
    _preview.frame=NSMakeRect(x,52,r,y-93);
    _depth.frame=NSMakeRect(w-207,y-36,190,22);
    _status.frame=NSMakeRect(x,y-34,r-(_mode.selectedSegment==0?0:200),22);
    _inspector.frame=NSMakeRect(x,y,250,24);
    _enable.frame=NSMakeRect(x+251,y,98,21);
    _info.frame=NSMakeRect(x,y+30,r,76);
    for(int i=0;i<14;i++){
        CGFloat l=x+(i%4)*r/4,t=y+28+26*(i/4);
        _labels[i].frame=NSMakeRect(l,t+2,64,20);
        _editors[i].frame=NSMakeRect(l+65,t,r/4-76,22);
    }
    _maskLabel.frame=NSMakeRect(x,y+146,143,20);
    _mask.frame=NSMakeRect(x+144,y+145,r-146,21);
    _motion.frame=NSMakeRect(x,y+178,110,21);
    _timeLabel.frame=NSMakeRect(x+117,y+181,92,21);
    _time.frame=NSMakeRect(x+215,y+178,r-218,22);
}
-(void)refresh{
    _graph.selected=_selected;
    [_graph update:_r];
    bool part=piece(_selected);
    _inspector.stringValue=[@"Inspect   /   " stringByAppendingString:title(_selected,_r)];
    _enable.hidden=!part;_info.hidden=part;
    for(int i=0;i<14;i++){
        _editors[i].hidden=_labels[i].hidden=!part;
        if(part)_editors[i].stringValue=[NSString stringWithFormat:@"%.8g",_r.parts[_selected-1].*fields[i]];
    }
    if(part)_enable.state=_r.parts[_selected-1].enabled;
    else if(_selected==source)_info.stringValue=@"wdas_cloud_half.vdb   ·   Float density\nThe uncut source is centered and scaled to fit the preview.";
    else if(_selected==merge)_info.stringValue=@"Maximum density across enabled pieces. Overlap keeps the denser sample. Click a dot beside a piece to mute it.";
    else if(_selected==deform)_info.stringValue=@"Experiment 1   ·   Enable Crown flow and scrub the frame slider. The motion samples the original density at every frame.";
    else _info.stringValue=@"Select a piece to see its placement and feathering. Pin output to edit in context. Click a dot to bypass a piece. Drag the graph to pan and scroll to zoom.";
    _mask.doubleValue=_r.mask;
    _motion.state=_r.motion;
    _time.integerValue=_r.frame;
    _time.enabled=_r.motion;
    _maskLabel.stringValue=[NSString stringWithFormat:@"Cut mask   %.0f%%",100*_r.mask];
    _timeLabel.stringValue=[NSString stringWithFormat:@"Frame %d / 144",_r.frame];
    _depth.hidden=_mode.selectedSegment==0;
    _title.stringValue=title(_pin.state?output:_selected,_r);
    [self layout];
}
-(void)select:(int)n{
    [_window makeFirstResponder:nil];
    _selected=n;
    [self request];
}
-(void)toggle:(int)n{
    if(piece(n))_r.parts[n-1].enabled=!_r.parts[n-1].enabled;
    if(n==deform)_r.motion=!_r.motion;
    [self request];
}
-(void)changed:(id)sender{
    if(sender==_enable){ [self toggle:_selected];return; }
    if(sender==_motion || sender==_time){
        _r.motion=_motion.state;
        _r.frame=std::lround(_time.doubleValue);
        if(!_pin.state && _selected<deform)_selected=deform;
    }
    if(sender==_mask)_r.mask=_mask.doubleValue;
    [self request];
}
-(void)controlTextDidEndEditing:(NSNotification*)n{
    if(!piece(_selected))return;
    NSTextField* f=n.object;
    auto next=_r;
    NSScanner* scanner=[NSScanner scannerWithString:f.stringValue];
    double value;
    if(![scanner scanDouble:&value] || !scanner.atEnd){
        [self refresh]; _status.stringValue=@"Enter a number";return;
    }
    next.parts[_selected-1].*fields[f.tag]=value;
    try{validate(next);}
    catch(const std::exception& e){ [self refresh];_status.stringValue=message(e);return; }
    _r=next; [self request];
}
-(void)fit:(id)sender{ [_graph fit]; }
-(void)reset:(id)sender{
    [_window makeFirstResponder:nil];
    _r=_defaults; _pin.state=0;_full.state=0;_mode.selectedSegment=0;_depth.doubleValue=.5;
    _file=nil;[self select:output];[_graph fit];
}
-(void)pressure{
    [_network purgeStages];
    dispatch_async(_queue,^{
        self->_engine->purge();
        dispatch_async(dispatch_get_main_queue(),^{ self->_memory.stringValue=@"Released under memory pressure"; });
    });
}
-(void)clear:(id)sender{
    [_network purgeStages];
    ++_serial;
    _status.stringValue=@"Releasing working memory…";
    dispatch_async(_queue,^{
        self->_engine->purge();
        dispatch_async(dispatch_get_main_queue(),^{
            self->_memory.stringValue=@"Cache 0 MiB   ·   Metal 0 MiB";
            self->_status.stringValue=@"Released. Select a node to reload.";
        });
    });
}
// Coalesce drag events before enqueueing, and discard stale requests on both
// sides of the worker. Only one VDB and one renderer can be resident at once.
-(void)request{
    [self refresh];
    uint64_t ticket=++_serial;
    _status.stringValue=_full.state?@"Rendering full quality…":@"Rendering draft…";
    _export.enabled=NO;
    Request req{_r,_pin.state?output:_selected,bool(_full.state),_mode.selectedSegment==2,
        _mode.selectedSegment==0?-1.f:_depth.floatValue};
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,140*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if(ticket!=self->_serial)return;
        dispatch_async(self->_queue,^{ @autoreleasepool {
            if(ticket!=self->_serial)return;
            try{
                auto start=NSDate.timeIntervalSinceReferenceDate;
                auto img=self->_engine->evaluate(req);
                if(ticket!=self->_serial)return;
                auto rep=bitmap(img);
                auto mem=[NSString stringWithFormat:@"Cache %zu / 192 MiB   ·   Metal %zu MiB",
                    self->_engine->cache()>>20,self->_engine->metal()>>20];
                auto status=[NSString stringWithFormat:@"%@   ·   %u × %u   ·   %.2f s%@",
                    req.full?@"Full":@"Draft",img.width,img.height,NSDate.timeIntervalSinceReferenceDate-start,
                    piece(req.node)&&!req.recipe.parts[req.node-1].enabled?@"   ·   Bypassed":@""];
                dispatch_async(dispatch_get_main_queue(),^{
                    if(ticket!=self->_serial)return;
                    self->_image=rep;
                    NSImage* image=[[NSImage alloc] initWithSize:rep.size];
                    [image addRepresentation:rep];
                    self->_preview.image=image;
                    self->_status.stringValue=status;self->_memory.stringValue=mem;
                    self->_export.enabled=YES;
                    if(self->_testing)[self smoke];
                });
            } catch(const std::exception& e){
                NSString* msg=message(e);
                dispatch_async(dispatch_get_main_queue(),^{
                    if(ticket==self->_serial)self->_status.stringValue=msg;
                    if(self->_testing){NSLog(@"%@",msg);exit(1);}
                });
            }
        }});
    });
}
-(void)open:(id)sender{
    auto panel=[NSOpenPanel openPanel];
    panel.directoryURL=[NSURL fileURLWithPath:downloads()];
    [panel beginSheetModalForWindow:_window completionHandler:^(NSModalResponse result){
        if(result!=NSModalResponseOK)return;
        try{
            auto r=decode([NSData dataWithContentsOfURL:panel.URL],self->_defaults);
            self->_file=panel.URL;self->_r=r;
            [self select:output];
        }catch(const std::exception& e){ self->_status.stringValue=message(e); }
    }];
}
-(void)write:(NSData*)data name:(NSString*)name recipe:(BOOL)recipe{
    auto panel=[NSSavePanel savePanel];
    panel.directoryURL=_file?_file.URLByDeletingLastPathComponent:[NSURL fileURLWithPath:downloads()];
    panel.nameFieldStringValue=name;
    [panel beginSheetModalForWindow:_window completionHandler:^(NSModalResponse result){
        if(result!=NSModalResponseOK)return;
        NSError* error=nil;
        if(![data writeToURL:panel.URL options:NSDataWritingAtomic error:&error]){
            self->_status.stringValue=error.localizedDescription?:@"Save failed";return;
        }
        if(recipe)self->_file=panel.URL;
        self->_status.stringValue=[@"Saved " stringByAppendingString:panel.URL.lastPathComponent];
    }];
}
-(void)save:(id)sender{
    [_window makeFirstResponder:nil];
    [self write:encode(_r) name:_file.lastPathComponent?:@"Cahokia.json" recipe:YES];
}
-(void)export:(id)sender{
    [self write:[_image representationUsingType:NSBitmapImageFileTypePNG properties:@{}] name:@"Cahokia.png" recipe:NO];
}
-(NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication*)app{
    return [_network cancelBeforeQuit]?NSTerminateLater:NSTerminateNow;
}
-(BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)app{return YES;}

// Exercise the actual window and render queue when launched by smoke.sh.
-(void)smoke{
    NSString* folder=[NSString stringWithUTF8String:getenv("CAHOKIA_SMOKE")];
    [self->_root displayIfNeeded];
    auto rep=[_root bitmapImageRepForCachingDisplayInRect:_root.bounds];
    [_root cacheDisplayInRect:_root.bounds toBitmapImageRep:rep];
    NSString* file=[folder stringByAppendingPathComponent:[NSString stringWithFormat:@"viewer%d.png",_testStep]];
    if(![[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:YES])exit(2);
    NSLog(@"Step %d %@ %@",_testStep,_status.stringValue,_memory.stringValue);
    switch(_testStep++){
        case 0: [self select:2];break;
        case 1: _pin.state=1;[self toggle:2];break;
        case 2: {
            _r.parts[1].y+=12;
            auto data=encode(_r);
            if(decode(data,_defaults).parts!=_r.parts)exit(3);
            _pin.state=0;_mode.selectedSegment=2;[self toggle:2];break;
        }
        case 3: _mode.selectedSegment=1; [self select:source];break;
        case 4: _r.motion=true;_r.frame=72;_mode.selectedSegment=0;[self select:deform];break;
        case 5: _r=_defaults; _full.state=1;[self select:output];break;
        case 6:
            if(_selected!=output || !_full.state)exit(5);
            if(![[_image representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                writeToFile:[folder stringByAppendingPathComponent:@"full.png"] atomically:YES])exit(4);
            [NSApp terminate:nil];
    }
}
@end

int main(){ @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:(getenv("CAHOKIA_HERO_TEST")||getenv("CAHOKIA_SMOKE")||getenv("CAHOKIA_BASIC_TEST")||getenv("CAHOKIA_NETWORK_TEST"))?NSApplicationActivationPolicyAccessory:NSApplicationActivationPolicyRegular];
    static Viewer* delegate;
    delegate=[Viewer new];NSApp.delegate=delegate;
    NSMenu* menu=[NSMenu new];
    NSMenu* app=[NSMenu new];
    [app addItemWithTitle:@"Billowy Network…" action:@selector(network:) keyEquivalent:@"n"].target=delegate;
    [app addItemWithTitle:@"Cloud Assembly…" action:@selector(assembly:) keyEquivalent:@"1"].target=delegate;
    [app addItemWithTitle:@"Basic HIP Comparison…" action:@selector(basic:) keyEquivalent:@"2"].target=delegate;
    [app addItemWithTitle:@"Hero Cloud…" action:@selector(hero:) keyEquivalent:@"3"].target=delegate;
    [app addItemWithTitle:@"Quit Cahokia" action:@selector(terminate:) keyEquivalent:@"q"];
    [menu addItemWithTitle:@"" action:nil keyEquivalent:@""].submenu=app;
    NSMenu* edit=[[NSMenu alloc] initWithTitle:@"Edit"];
    [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    [menu addItemWithTitle:@"Edit" action:nil keyEquivalent:@""].submenu=edit;
    NSApp.mainMenu=menu;
    [NSApp run];
} }
