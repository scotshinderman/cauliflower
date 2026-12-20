#import "Network.hpp"
#include "NetworkVolume.hpp"
#include "Basic.hpp"
#include <algorithm>

// The inventory owns the links, port order and layout. The Disney source is
// a viewer reference and is deliberately outside the 28 SOPs.
static NSColor* color(double r,double g,double b){
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1];
}
static NSColor* teal(){return color(.32,.86,.77);}
static NSColor* amber(){return color(1,.73,.43);}
static NSRect nodeBox(NSDictionary* n){
    NSArray<NSNumber*>* at=n[@"at"];
    return NSMakeRect(14+at[0].intValue*213,14+at[1].intValue*61,181,37);
}
@interface NetworkCanvas:NSView
@property(nonatomic,copy) NSArray<NSDictionary*>* nodes;
@property(nonatomic,copy) void (^choose)(NSInteger);
@property(nonatomic) NSInteger selected;
@property(nonatomic) BOOL disney;
@property(nonatomic,copy) void (^showDisney)(void);
-(void)fit;
@end
@implementation NetworkCanvas {
    CGFloat _zoom;
    NSPoint _offset,_last;
    NSSize _previous;
}
-(BOOL)isFlipped{return YES;}
-(void)fit{
    _previous=self.bounds.size;
    _zoom=MIN(_previous.width/638.,_previous.height/675.);
    _offset=NSMakePoint((_previous.width-638*_zoom)/2,(_previous.height-675*_zoom)/2);
    self.needsDisplay=YES;
}
-(void)drawRect:(NSRect)dirty{
    [color(.065,.08,.105) setFill];NSRectFill(self.bounds);
    if(!NSEqualSizes(self.bounds.size,_previous))[self fit];
    if(!_zoom)return;
    [NSGraphicsContext saveGraphicsState];
    auto tx=[NSAffineTransform transform];
    [tx translateXBy:_offset.x yBy:_offset.y];[tx scaleBy:_zoom];[tx concat];
    for(int y=0;y<675;y+=16)for(int x=0;x<638;x+=16){
        [color(.15,.18,.21) setFill];NSRectFill(NSMakeRect(x,y,1.4,1.4));
    }
    // Reference tile has no HIP ports. Keep it separate from the network.
    auto tile=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(14,14,181,66) xRadius:7 yRadius:7];
    [(_disney?color(.32,.22,.15):color(.17,.15,.14)) setFill];[tile fill];
    [amber() setStroke];tile.lineWidth=_disney?2:1;[tile stroke];
    [@"Disney VDB" drawAtPoint:NSMakePoint(26,24)
        withAttributes:@{NSFontAttributeName:[NSFont boldSystemFontOfSize:15],NSForegroundColorAttributeName:amber()}];
    [@"External reference" drawAtPoint:NSMakePoint(26,47)
        withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13],NSForegroundColorAttributeName:NSColor.whiteColor}];
    NSArray* names=[_nodes valueForKey:@"name"];
    for(NSDictionary* node in _nodes){
        NSRect b=nodeBox(node);
        NSArray* inputs=node[@"inputs"];
        for(NSUInteger j=0;j<inputs.count;j++){
            NSUInteger i=[names indexOfObject:inputs[j]];
            if(i==NSNotFound)continue;
            NSRect a=nodeBox(_nodes[i]);
            BOOL active=!_disney && (i==_selected || node==_nodes[_selected]);
            NSColor* stroke=active?teal():color(.43,.51,.60);
            [stroke setStroke];[stroke setFill];
            auto path=[NSBezierPath bezierPath];
            CGFloat shift=(j-(inputs.count-1)*.5)*31;
            NSPoint p,q;
            if(b.origin.x-a.origin.x>300){
                p=NSMakePoint(NSMidX(a),NSMaxY(a));q=NSMakePoint(NSMidX(b),NSMaxY(b));
                [path moveToPoint:p];[path lineToPoint:NSMakePoint(p.x,668)];
                [path lineToPoint:NSMakePoint(q.x,668)];[path lineToPoint:q];
            }else if(a.origin.x==b.origin.x && fabs(a.origin.y-b.origin.y)<65){
                BOOL down=b.origin.y>a.origin.y;
                p=NSMakePoint(NSMidX(a),down?NSMaxY(a):NSMinY(a));
                q=NSMakePoint(NSMidX(b)+shift,down?NSMinY(b):NSMaxY(b));
                [path moveToPoint:p];[path lineToPoint:q];
            }else{
                // Long links use the inter-column gutter, including the clip bypass.
                BOOL right=NSMidX(b)>NSMidX(a);
                if(a.origin.x==b.origin.x)right=NSMidX(b)>400;
                p=NSMakePoint(right?NSMaxX(a):NSMinX(a),NSMidY(a));
                q=NSMakePoint((right!=(a.origin.x==b.origin.x))?NSMinX(b):NSMaxX(b),NSMidY(b)+shift*.25);
                CGFloat gutter=p.x+(right?1:-1)*(a.origin.x==b.origin.x?8:20);
                [path moveToPoint:p];[path lineToPoint:NSMakePoint(gutter,p.y)];
                [path lineToPoint:NSMakePoint(gutter,q.y)];[path lineToPoint:q];
            }
            path.lineWidth=active?2.4:1.35;[path stroke];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(q.x-3.5,q.y-3.5,7,7)] fill];
        }
    }
    for(NSUInteger i=0;i<_nodes.count;i++){
        NSRect box=nodeBox(_nodes[i]);
        BOOL selected=!_disney && i==_selected;
        auto path=[NSBezierPath bezierPathWithRoundedRect:box xRadius:6 yRadius:6];
        [(selected?color(.10,.29,.32):color(.14,.17,.215)) setFill];[path fill];
        [(selected?teal():color(.26,.31,.37)) setStroke];path.lineWidth=selected?2:1;[path stroke];
        [(i<3?teal():color(.48,.53,.60)) setFill];
        NSRectFill(NSMakeRect(box.origin.x+6,box.origin.y+8,3,21));
        NSString* name=_nodes[i][@"name"];
        if([name isEqual:@"HERO_CLOUD_AMBIEND_OCCLUSION"])name=@"HERO · Ambient occlusion";
        CGFloat font=MIN(14.,14*157/[name sizeWithAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:14 weight:NSFontWeightMedium]}].width);
        [name drawAtPoint:NSMakePoint(box.origin.x+15,NSMidY(box)-font*.62)
           withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:font weight:NSFontWeightMedium],
                            NSForegroundColorAttributeName:selected?NSColor.whiteColor:color(.83,.87,.93)}];
    }
    [NSGraphicsContext restoreGraphicsState];
}
-(void)mouseDown:(NSEvent*)e{
    _last=[self convertPoint:e.locationInWindow fromView:nil];
    auto p=NSMakePoint((_last.x-_offset.x)/_zoom,(_last.y-_offset.y)/_zoom);
    if(NSPointInRect(p,NSMakeRect(14,14,181,66))){self.showDisney();return;}
    for(NSUInteger i=0;i<_nodes.count;i++)if(NSPointInRect(p,nodeBox(_nodes[i]))){self.choose(i);break;}
}
-(void)mouseDragged:(NSEvent*)e{
    auto p=[self convertPoint:e.locationInWindow fromView:nil];
    _offset.x+=p.x-_last.x;_offset.y+=p.y-_last.y;_last=p;
    self.needsDisplay=YES;
}
-(void)zoomBy:(CGFloat)factor event:(NSEvent*)e{
    auto p=[self convertPoint:e.locationInWindow fromView:nil];
    CGFloat scale=std::clamp(_zoom*factor,.4,3.)/_zoom;
    _offset.x=p.x+(_offset.x-p.x)*scale;_offset.y=p.y+(_offset.y-p.y)*scale;
    _zoom*=scale;self.needsDisplay=YES;
}
-(void)magnifyWithEvent:(NSEvent*)e{ [self zoomBy:1+e.magnification event:e]; }
-(void)scrollWheel:(NSEvent*)e{ [self zoomBy:exp(e.scrollingDeltaY*.012) event:e]; }
@end

@interface NetworkRoot:NSView @end
@implementation NetworkRoot
-(BOOL)isFlipped{return YES;}
-(void)drawRect:(NSRect)r{[color(.105,.12,.15) setFill]; NSRectFill(r);}
@end

static NSBitmapImageRep* bitmap(const cloud::Image& img){
    auto bytes=img.rgb();
    auto rep=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil pixelsWide:img.width pixelsHigh:img.height
        bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
        bytesPerRow:img.width*3 bitsPerPixel:24];
    memcpy(rep.bitmapData,bytes.data(),bytes.size());
    return rep;
}
static NSImage* picture(NSBitmapImageRep* rep){
    auto image=[[NSImage alloc] initWithSize:rep.size];[image addRepresentation:rep];return image;
}
static NSString* text(const std::string& s){return [NSString stringWithUTF8String:s.c_str()];}
static NSString* latest(NSString* base){
    auto fm=NSFileManager.defaultManager;
    NSString* root=[base stringByAppendingPathComponent:@"Shape/runs"];
    NSArray* runs=[[fm contentsOfDirectoryAtPath:root error:nil] sortedArrayUsingSelector:@selector(compare:)];
    for(NSString* name in runs.reverseObjectEnumerator){
        NSString* dir=[root stringByAppendingPathComponent:name];
        NSData* raw=[NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"shape.json"]];
        if(!raw)continue;
        NSDictionary* manifest=[NSJSONSerialization JSONObjectWithData:raw options:0 error:nil];
        if([manifest[@"pass"] boolValue] && [manifest[@"lift"] doubleValue]==1 &&
           [fm fileExistsAtPath:[dir stringByAppendingPathComponent:@"density.vdb"]])return dir;
    }
    return nil;
}

@implementation NetworkWindow {
    NSWindow* _window;
    NetworkRoot* _root;
    NetworkCanvas* _canvas;
    NSButton *_fit,*_expand,*_reload;
    NSTextField *_heading,*_legend,*_title,*_info,*_a,*_b,*_status;
    NSSegmentedControl *_view,*_tabs,*_style;
    NSTableView* _table;
    NSScrollView* _scroll;
    NSImageView *_left,*_right;
    NSImage* _images[2][2];
    NSImage* _particles[2];
    NSArray* _pointRows[2];
    NSArray* _grids[2];
    NSArray* _rows;
    NSString* _run;
    dispatch_queue_t _worker;
    BOOL _loading;
}
-(NSTextField*)label:(NSString*)name size:(int)size{
    auto l=[NSTextField labelWithString:name];
    l.font=[NSFont systemFontOfSize:size weight:NSFontWeightMedium];
    l.lineBreakMode=NSLineBreakByTruncatingTail;
    [_root addSubview:l];return l;
}
-(NSSegmentedControl*)segments:(NSArray*)names{
    auto c=[NSSegmentedControl segmentedControlWithLabels:names trackingMode:NSSegmentSwitchTrackingSelectOne
        target:self action:@selector(change:)];
    c.selectedSegment=0;[_root addSubview:c];return c;
}
-(instancetype)initWithQueue:(dispatch_queue_t)queue{
    if(!(self=[super init]))return nil;
    _worker=queue;
    auto screen=NSScreen.mainScreen.visibleFrame;
    auto rect=NSMakeRect(0,0,MIN(1520,screen.size.width-30),MIN(936,screen.size.height-52));
    _window=[[NSWindow alloc] initWithContentRect:rect styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|
        NSWindowStyleMaskResizable|NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    _window.title=@"Cahokia   /   Basic Billowy Cloud";
    _window.releasedWhenClosed=NO;
    _window.contentMinSize=NSMakeSize(1080,640);
    _window.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _root=[[NetworkRoot alloc] initWithFrame:rect];_window.contentView=_root;
    _canvas=[NetworkCanvas new];
    auto file=[NSBundle.mainBundle pathForResource:@"Billowy" ofType:@"json"];
    _canvas.nodes=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:file] options:0 error:nil];
    _canvas.selected=2;
    __weak NetworkWindow* weak=self;
    _canvas.choose=^(NSInteger index){[weak select:index];};
    _canvas.showDisney=^{[weak disney];};
    [_root addSubview:_canvas];
    _heading=[self label:@"Basic Billowy    /    28 nodes" size:16];
    _legend=[self label:@"Teal   ·   Native results       Gray   ·   HIP settings only" size:12];
    _legend.textColor=NSColor.secondaryLabelColor;
    _fit=[NSButton buttonWithTitle:@"Fit" target:_canvas action:@selector(fit)];
    _expand=[NSButton checkboxWithTitle:@"Hide graph" target:self action:@selector(change:)];
    _reload=[NSButton buttonWithTitle:@"Reload" target:self action:@selector(load)];
    _view=[self segments:@[@"Compare",@"Procedural",@"Disney",@"Points"]];
    _style=[self segments:@[@"Shaded",@"Slice"]];
    _tabs=[self segments:@[@"Attributes",@"Parameters",@"Inputs"]];
    _title=[self label:@"" size:16];
    _info=[self label:@"" size:12];_info.textColor=NSColor.secondaryLabelColor;
    _a=[self label:@"" size:13];_a.textColor=teal();
    _b=[self label:@"Disney   /   Half resolution" size:13];_b.textColor=amber();
    _status=[self label:@"" size:12];_status.textColor=NSColor.secondaryLabelColor;
    _left=[NSImageView new];_right=[NSImageView new];
    for(NSImageView* img in @[_left,_right]){
        img.imageScaling=NSImageScaleProportionallyUpOrDown;
        img.wantsLayer=YES;img.layer.backgroundColor=color(.055,.067,.09).CGColor;
    }
    _scroll=[NSScrollView new];_scroll.hasVerticalScroller=YES;_scroll.hasHorizontalScroller=YES;
    _table=[NSTableView new];_table.delegate=self;_table.dataSource=self;
    _table.usesAlternatingRowBackgroundColors=YES;
    _table.rowHeight=22;_table.allowsMultipleSelection=YES;
    _table.columnAutoresizingStyle=NSTableViewLastColumnOnlyAutoresizingStyle;
    _scroll.documentView=_table;
    for(NSView* v in @[_fit,_expand,_reload,_scroll,_left,_right])[_root addSubview:v];
    _window.delegate=self;
    [_window center];[self refresh];
    return self;
}
-(void)show{
    if(!getenv("CAHOKIA_NETWORK_TEST")){
        [_window makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];
    }
    if(!_images[0][0] || !_images[1][0])[self load];
}
-(void)windowDidResize:(NSNotification*)n{[self layout];}
-(void)layout{
    CGFloat w=_root.bounds.size.width,h=_root.bounds.size.height;
    BOOL hide=_expand.state,compare=_view.selectedSegment==0;
    CGFloat l=hide?0:std::min(690.,w*.455),x=l+16,r=w-x-16;
    for(NSView* v in @[_canvas,_fit,_legend,_heading])v.hidden=hide;
    _heading.frame=NSMakeRect(16,16,275,24);
    _canvas.frame=NSMakeRect(12,53,MAX(l-14,1),h-94);
    _fit.frame=NSMakeRect(l-70,12,62,30);
    _legend.frame=NSMakeRect(16,h-30,MAX(1,l-20),20);
    _expand.frame=NSMakeRect(x,18,105,22);
    _view.frame=NSMakeRect(x+110,14,307,28);
    _style.frame=NSMakeRect(x+r-138,14,138,28);
    CGFloat width=compare?(r-10)*.5:r;
    CGFloat height=MIN(h-303,ceil(width*.625));
    _a.frame=NSMakeRect(x,52,width,20);_b.frame=NSMakeRect(x+width+10,52,width,20);
    _left.frame=NSMakeRect(x,78,width,height);_right.frame=NSMakeRect(x+width+10,78,width,height);
    _b.hidden=_right.hidden=!compare;
    CGFloat y=height+93;
    _title.frame=NSMakeRect(x,y,r-286,25);_tabs.frame=NSMakeRect(x+r-280,y,280,27);
    _info.frame=NSMakeRect(x,y+31,r,21);
    _scroll.frame=NSMakeRect(x,y+59,r,h-y-103);
    _status.frame=NSMakeRect(x,h-31,r-85,20);_reload.frame=NSMakeRect(w-94,h-37,82,30);
}
-(NSInteger)numberOfRowsInTableView:(NSTableView*)table{return _rows.count;}
-(NSView*)tableView:(NSTableView*)table viewForTableColumn:(NSTableColumn*)col row:(NSInteger)row{
    NSTextField* f=[table makeViewWithIdentifier:col.identifier owner:self];
    if(!f){
        f=[NSTextField labelWithString:@""];
        f.identifier=col.identifier;
        f.font=[NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
        f.lineBreakMode=NSLineBreakByTruncatingTail;
    }
    f.stringValue=_rows[row][col.identifier.integerValue];f.toolTip=f.stringValue;return f;
}
-(void)columns:(NSArray*)names rows:(NSArray*)rows{
    _rows=rows;
    for(NSTableColumn* col in _table.tableColumns.copy)[_table removeTableColumn:col];
    for(NSUInteger i=0;i<names.count;i++){
        auto col=[[NSTableColumn alloc] initWithIdentifier:@(i).stringValue];
        col.title=names[i];col.width=names.count==5?(i?112:64):(i?380:183);
        [_table addTableColumn:col];
    }
    [_table reloadData];[_table sizeLastColumnToFit];
    if(_rows.count)[_table scrollRowToVisible:0];
}
-(void)disney{
    _view.selectedSegment=2;
    [self change:_view];
}
-(void)select:(NSInteger)i{
    _canvas.selected=i;
    _view.selectedSegment=i<2?3:(i==2?1:0);
    _tabs.selectedSegment=i<3?0:1;
    [self refresh];
}
-(void)change:(id)sender{
    if(sender==_view){
        if(_view.selectedSegment==3 && _canvas.selected>1)_canvas.selected=1;
        if(_view.selectedSegment<3)_canvas.selected=2;
        _tabs.selectedSegment=0;
    }
    [self refresh];
}
-(void)refresh{
    NSInteger i=_canvas.selected,mode=_view.selectedSegment;
    BOOL disney=mode==2,pts=mode==3;
    _canvas.disney=disney;
    _canvas.needsDisplay=YES;
    _style.enabled=!pts;
    int style=int(_style.selectedSegment);
    _left.image=pts?_particles[i]:_images[disney][style];
    _right.image=_images[1][style];
    NSDictionary* node=_canvas.nodes[i];
    _a.stringValue=pts?node[@"name"]:(disney?_b.stringValue:@"Procedural   /   VDB from Particles");
    _a.textColor=disney?amber():teal();
    _title.stringValue=disney?@"Disney   /   VDB Read":node[@"name"];
    _title.toolTip=_title.stringValue;
    _info.stringValue=i>=3?@"HIP settings only. The preview stays on the two source volumes.":
        (pts?@"Point number, center and radius in scene units":
        (disney?@"Walt Disney Animation Studios   ·   wdas_cloud_half.vdb":
        [NSString stringWithFormat:@"%lu spheres   ·   Cached noise samples   ·   Native Mountain and OpenVDB",(unsigned long)_pointRows[0].count]));
    [_tabs setEnabled:!disney forSegment:1];[_tabs setEnabled:!disney forSegment:2];
    [_tabs setEnabled:i<3 forSegment:0];
    _info.toolTip=_info.stringValue;
    [self layout];
    if(_tabs.selectedSegment==1){
        [self columns:@[@"Saved parameter",@"HIP value"] rows:node[@"parameters"]];
    }else if(_tabs.selectedSegment==2){
        NSMutableArray* rows=[NSMutableArray array];
        for(NSString* name in node[@"inputs"])[rows addObject:@[@(rows.count).stringValue,name]];
        [self columns:@[@"Input port",@"Source"] rows:rows];
    }else if(pts){
        [self columns:@[@"Point",@"P.x",@"P.y",@"P.z",@"pscale"] rows:_pointRows[i]];
    }else{
        [self columns:@[@"Grid attribute",@"Value"] rows:_grids[disney]];
    }
}
-(void)load{
    if(_loading)return;
    _loading=YES;_reload.enabled=NO;
    NSString* base=[NSHomeDirectory() stringByAppendingPathComponent:@"Downloads/Cahokia-study"];
    _run=latest(base);
    NSString* test=NSProcessInfo.processInfo.environment[@"CAHOKIA_NETWORK_TEST"];
    _status.stringValue=@"Loading procedural particles and density…";
    for(int j=0;j<2;j++){
        _images[j][0]=_images[j][1]=nil;
        _particles[j]=nil;_grids[j]=_pointRows[j]=nil;
    }
    [self refresh];
    dispatch_async(_worker,^{ @autoreleasepool{
        NSMutableArray* errors=[NSMutableArray array];
        for(int idx=0;idx<2;idx++){
            @autoreleasepool{
                try{
                    if(!idx){
                        if(!self->_run)throw std::runtime_error("Run shape.py --vdb first");
                        for(int j=0;j<2;j++){
                            NSString* path=[self->_run stringByAppendingPathComponent:j?@"mountain.points":@"shape3.points"];
                            auto pts=basic::readPoints(path.fileSystemRepresentation);
                            NSMutableArray* rows=[NSMutableArray array];
                            for(auto p:pts){
                                NSMutableArray* row=[NSMutableArray arrayWithObject:@(rows.count).stringValue];
                                for(float v:{p.x,p.y,p.z,p.r})[row addObject:[NSString stringWithFormat:@"%.6f",v]];
                                [rows addObject:row];
                            }
                            auto rep=bitmap(basic::spheres(pts,false));
                            dispatch_async(dispatch_get_main_queue(),^{
                                self->_particles[j]=picture(rep);self->_pointRows[j]=rows;[self refresh];
                            });
                        }
                    }
                    auto file=idx?[NSHomeDirectory() stringByAppendingPathComponent:@"Downloads/wdas_cloud/wdas_cloud_half.vdb"]:
                        [self->_run stringByAppendingPathComponent:@"density.vdb"];
                    cloud::Renderer gpu(NSBundle.mainBundle.resourcePath.fileSystemRepresentation);
                    auto result=network::render(file.fileSystemRepresentation,idx,gpu);
                    auto image=bitmap(result.shaded),slice=bitmap(result.slice);
                    NSMutableArray* rows=[NSMutableArray array];
                    for(auto& [key,value]:result.attributes)[rows addObject:@[text(key),text(value)]];
                    if(test){
                        NSString* png=[test stringByAppendingPathComponent:idx?@"disney.png":@"procedural.png"];
                        if(![[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:png atomically:YES])
                            throw std::runtime_error("Could not export preview");
                    }
                    dispatch_async(dispatch_get_main_queue(),^{
                        self->_images[idx][0]=picture(image);self->_images[idx][1]=picture(slice);
                        self->_grids[idx]=rows;
                        if(!idx)self->_status.stringValue=@"Loading Disney VDB and rendering with Metal…";
                        [self refresh];
                    });
                }catch(const std::exception& e){[errors addObject:text(e.what())];}
            }
        }
        dispatch_async(dispatch_get_main_queue(),^{
            self->_loading=NO;self->_reload.enabled=YES;
            self->_status.stringValue=errors.count?[errors componentsJoinedByString:@"  ·  "]:
                [@"Metal   ·   1200 × 750   ·   Run " stringByAppendingString:self->_run.lastPathComponent];
            self->_status.toolTip=self->_status.stringValue;
            if(test)[self verify:test];
        });
    }});
}
-(void)verify:(NSString*)folder{
    _canvas.showDisney();
    BOOL ok=_canvas.disney && _rows.count>=9 && _canvas.nodes.count==28 && _images[0][0] && _images[1][0];
    for(int i=0;i<28;i++){
        [self select:i];
        if(i<2)ok &= _rows.count==407 && _left.image!=nil;
        if(i==2)ok &= _rows.count>=9;
        _tabs.selectedSegment=2;[self refresh];
        ok &= _rows.count==[_canvas.nodes[i][@"inputs"] count];
    }
    [self select:0];
    [_root layoutSubtreeIfNeeded];
    auto points=[_root bitmapImageRepForCachingDisplayInRect:_root.bounds];
    [_root cacheDisplayInRect:_root.bounds toBitmapImageRep:points];
    ok &= [[points representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[folder stringByAppendingPathComponent:@"points.png"] atomically:YES];
    for(int i:{2,1,0}){
        _view.selectedSegment=i;[self change:_view];
        _style.selectedSegment=1;[self refresh];ok &= _left.image!=nil;
    }
    _style.selectedSegment=0;[self refresh];
    [_root layoutSubtreeIfNeeded];
    auto rep=[_root bitmapImageRepForCachingDisplayInRect:_root.bounds];
    [_root cacheDisplayInRect:_root.bounds toBitmapImageRep:rep];
    ok &= [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[folder stringByAppendingPathComponent:@"network.png"] atomically:YES];
    NSLog(@"Network test %d %@",ok,_status.stringValue);
    exit(ok?0:1);
}
@end
