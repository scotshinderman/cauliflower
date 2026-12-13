#import <Cocoa/Cocoa.h>
#include "integrate.hpp"
#include <atomic>

static NSColor *rgb(unsigned c){
    return [NSColor colorWithSRGBRed:(c>>16)/255. green:((c>>8)&255)/255. blue:(c&255)/255. alpha:1];
}
static void label(NSString *s,double x,double y,double size,unsigned color=0xe4eef6){
    [s drawAtPoint:NSMakePoint(x,y) withAttributes:@{NSForegroundColorAttributeName:rgb(color),
        NSFontAttributeName:[NSFont systemFontOfSize:size weight:NSFontWeightMedium]}];
}
static NSBitmapImageRep *bitmap(int w,int h){
    return [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil pixelsWide:w pixelsHigh:h bitsPerSample:8
        samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:4*w bitsPerPixel:32];
}
template<int W> static void panel(const Frame<W> &f,int mode,NSRect rect,bool anomaly,bool reference=false){
    constexpr int N=W;
    int h=mode?Z:N;
    auto pic=bitmap(N,h);
    const unsigned water[]={0x08162b,0x164468,0x287e9e,0x86c7d6,0xe8f3f8,0xffffff};
    const unsigned flow[]={0x1ab6fb,0x15568e,0x101b2a,0x913e35,0xffbb58};
    const unsigned matched[]={0x000882,0x1a239d,0x3b42a8,0x5a61b7,0x7a7ec6,0x989ed2,0xb6bae0,0xd8d9eb,0xf6f6f9};
    auto ramp=reference?matched:mode==1?flow:water;
    int last=reference?8:mode==1?4:5;
    for(int y=0;y<h;y++)for(int x=0;x<N;x++){
        int i=y*N+x;
        float value=mode==0?(anomaly?.5f+(f.path[i]-f.mean)/60:f.path[i]/120):
                    mode==1?.5f+f.section[2*i]/4:f.section[2*i+1]/.6f;
        if(reference)value=f.path[i]/80;
        float u=std::clamp(value,0.f,1.f)*last;
        int a=std::min(last-1,int(u));
        auto dst=pic.bitmapData+4*((h-1-y)*N+x);
        for(int j=0;j<3;j++){
            int shift=16-8*j;
            int lo=(ramp[a]>>shift)&255,hi=(ramp[a+1]>>shift)&255;
            dst[j]=lo+(hi-lo)*(u-a);
        }
        dst[3]=255;
    }
    NSGraphicsContext.currentContext.imageInterpolation=NSImageInterpolationHigh;
    [pic drawInRect:rect];

}
template<int W> static void draw(const Frame<W> &f,NSSize size,bool anomaly){
    [rgb(0x0b111b) setFill];NSRectFill(NSMakeRect(0,0,size.width,size.height));
    double d=std::min((size.width-84)/2,size.height-178),left=(size.width-2*d-28)/2,right=left+d+28;
    double y=(size.height-d)/2-4,top=y+d,h=d*1500/3360;
    label(W==96?@"RF01    /    35 m":@"RF01    /    17.5 m",left,top+37,17,0x72d9d2);
    int t=round(f.t);
    label([NSString stringWithFormat:@"%02d:%02d:%02d     •     Mean %.1f g/m²     •     Peak |w| %.2f m/s",t/3600,t/60%60,t%60,f.mean,f.peak],right,top+37,15);
    label(anomaly?@"Liquid water path   /   departure from mean":@"Liquid water path   /   overhead",left,top+12,16);
    label(@"Vertical velocity   /   central section",right,top+12,16);
    panel(f,0,NSMakeRect(left,y,d,d),anomaly);
    panel(f,1,NSMakeRect(right,top-h,d,h),false);
    panel(f,2,NSMakeRect(right,y,d,h),false);
    label(@"Cloud liquid   /   same section",right,y+h+5,14);
    label(@"−2   ↓     0     ↑   +2 m/s",right+d-153,top+13,12,0xb2c8d7);
    label(@"0 – 0.6 g/kg",right+d-81,y+h+6,12,0xb2c8d7);
    label(anomaly?@"−30 to +30 g/m²    •    3.36 km square":@"0 to 120 g/m²    •    3.36 km square",left,y-26,13,0xb2c8d7);
    label(@"3.36 km across   ×   1.50 km high",right,y-26,13,0xb2c8d7);
    label(@"Slice 1,697.5 m",left+d-108,y-26,13,0xffce65);
}
using Fine = Frame<192>;
static NSString *referenceDir;
static void triple(const Snapshot &lo,const Fine &hi,NSSize size){
    [rgb(0x0b111b) setFill];NSRectFill(NSMakeRect(0,0,size.width,size.height));
    double d=std::min((size.width-88)/3,size.height-192);
    double left=(size.width-3*d-36)/2,step=d+18,y=(size.height-d)/2,top=y+d;
    int t=round(lo.t),j=((t/30-80)%101+101)%101;
    label([NSString stringWithFormat:@"Liquid water path     /     %02d:%02d:%02d",t/3600,t/60%60,t%60],left,top+45,16,0x72d9d2);
    label(N==192?@"17.5 m    •    Original":@"35 m    •    96²",left,top+12,16);
    label(N==192?@"17.5 m    •    Inversion cooling":@"17.5 m    •    192²",left+step,top+12,16);
    label([NSString stringWithFormat:@"PyCLES    •    clip %.2f s",6+j/15.],left+2*step,top+12,16);
    panel(lo,0,NSMakeRect(left,y,d,d),false,true);
    panel(hi,0,NSMakeRect(left+step,y,d,d),false,true);
    NSString *path=[referenceDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%04d.png",j]];
    auto ref=[[NSImage alloc]initWithContentsOfFile:path];
    if(!ref)label(@"Missing reference frame",left+2*step,y+d/2,14);
    [ref drawInRect:NSMakeRect(left+2*step,y,d,d)];
    label([NSString stringWithFormat:@"Mean %.1f g/m²",lo.mean],left,y-27,13,0xb2c8d7);
    label([NSString stringWithFormat:@"Mean %.1f g/m²",hi.mean],left+step,y-27,13,0xb2c8d7);
    label(@"Retimed clip   •   no model clock",left+2*step,y-27,13,0xffce65);
    label(@"3.36 km square     /     Approximate reference colors     /     White above 80 g/m²",left,y-54,13,0xb2c8d7);
}

static void compareFrames(const Snapshot &lo,const Fine &hi,NSSize size,int mode,bool anomaly){
    if(mode==4){triple(lo,hi,size);return;}
    if(mode==2){draw(lo,size,anomaly);return;}
    if(mode==3){draw(hi,size,anomaly);return;}
    [rgb(0x0b111b) setFill];NSRectFill(NSMakeRect(0,0,size.width,size.height));
    double d=std::min((size.width-84)/2,size.height-178);
    double left=(size.width-2*d-28)/2,right=left+d+28;
    double y=(size.height-d)/2,top=y+d,h=d*1500/3360;
    int t=round(lo.t);
    label(@"DYCOMS-II    /    RF01",left,top+37,16,0x72d9d2);
    label([NSString stringWithFormat:@"%02d:%02d:%02d     •     3.36 km × 3.36 km     •     5 m vertical",t/3600,t/60%60,t%60],right,top+37,14);
    auto column=[&](auto &f,double x,NSString *name){
        label(name,x,top+9,17);
        label([NSString stringWithFormat:@"Mean %.1f g/m²    •    Peak |w| %.2f m/s",f.mean,f.peak],x+d-251,top+11,13,0xb2c8d7);
        if(mode==0) panel(f,0,NSMakeRect(x,y,d,d),anomaly);
        else{
            panel(f,1,NSMakeRect(x,top-h,d,h),false);
            panel(f,2,NSMakeRect(x,y,d,h),false);
            label(@"Cloud liquid     0 – 0.6 g/kg",x,y+h+6,13);
        }
    };
    column(lo,left,N==192?@"Original":@"35 m   /   96²");
    column(hi,right,N==192?@"Inversion cooling":@"17.5 m   /   192²");
    label(mode?@"Vertical velocity    •    blue ↓ −2 to orange ↑ +2 m/s":
          anomaly?@"Liquid water path relative to mean    •    ±30 g/m²":@"Liquid water path    •    0 – 120 g/m²",left,y-25,13,0xb2c8d7);
    label(mode?@"Both sections at y = 1,697.5 m    •    1,500 m high":@"Saved section    •    y = 1,697.5 m",right,y-25,13,0xffce65);
}

static constexpr double savedY=1697.5/3360.;
@interface Canvas:NSView
@property(nonatomic,strong) NSData *snapshotData;
@property BOOL anomaly,dragging,showGuide;
@property double guide;
@property int mode;
@property(nonatomic,strong) NSData *detail;
@property int index;
@end
@implementation Canvas
// Match the drawing rectangles in triple, compareFrames and draw.
-(int)maps:(NSRect *)r {
    auto size=self.bounds.size;
    int mode=self.detail?self.mode:2;
    if(mode==1)return 0;
    bool trio=mode==4,solo=mode==2||mode==3;
    int count=trio?3:solo?1:2;
    double d=trio?std::min((size.width-88)/3,size.height-192):std::min((size.width-84)/2,size.height-178);
    double gap=trio?18:28;
    double x=(size.width-(trio?3:2)*d-(trio?36:28))/2;
    for(int i=0;i<count;i++)r[i]=NSMakeRect(x+i*(d+gap),(size.height-d)/2-(solo?4:0),d,d);
    return count;
}
-(void)resetCursorRects{
    if(!self.showGuide)return;
    NSRect r[3];int n=[self maps:r];
    for(int i=0;i<n;i++)[self addCursorRect:r[i] cursor:NSCursor.resizeUpDownCursor];
}
-(void)place:(NSPoint)p reset:(BOOL)reset{
    NSRect r[3];int n=[self maps:r];
    for(int i=0;i<n;i++)if(self.dragging||NSPointInRect(p,r[i])){
        self.guide=reset?savedY:std::clamp((p.y-NSMinY(r[i]))/NSHeight(r[i]),0.,1.);
        self.dragging=!reset; self.needsDisplay=YES;return;
    }
}
-(void)mouseDown:(NSEvent*)e{
    if(self.showGuide)[self place:[self convertPoint:e.locationInWindow fromView:nil] reset:e.clickCount==2];
}
-(void)mouseDragged:(NSEvent*)e{
    if(self.dragging)[self place:[self convertPoint:e.locationInWindow fromView:nil] reset:NO];
}
-(void)mouseUp:(NSEvent*)e{self.dragging=NO;self.needsDisplay=YES;}
-(void)drawRect:(NSRect)dirty{
    if(self.detail && self.snapshotData){
        auto &first=*(const Snapshot*)self.snapshotData.bytes;
        auto &fine=((const Fine*)self.detail.bytes)[self.index];
        compareFrames(first,fine,self.bounds.size,self.mode,self.anomaly);
    }else if(self.snapshotData)draw(*(const Snapshot*)self.snapshotData.bytes,self.bounds.size,self.anomaly);
    if(!self.showGuide)return;
    NSRect r[3];int n=[self maps:r];
    for(int i=0;i<n;i++){
        double x=NSMinX(r[i]),x1=NSMaxX(r[i]),y=NSMinY(r[i])+NSHeight(r[i])*self.guide;
        double actual=NSMinY(r[i])+NSHeight(r[i])*savedY;
        if(fabs(y-actual)>3){
            [rgb(0x60ece3) setFill];
            NSRectFill(NSMakeRect(x-4,actual-1,11,2));NSRectFill(NSMakeRect(x1-7,actual-1,11,2));
        }
        auto line=[NSBezierPath bezierPath];CGFloat dash[]={5,5};
        [line setLineDash:dash count:2 phase:0];
        [line moveToPoint:NSMakePoint(x,y)];[line lineToPoint:NSMakePoint(x1,y)];
        [rgb(0xffc452) setStroke];[line stroke];
        [rgb(0xffc452) setFill];
        for(double edge:{x,x1})[[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(edge-4,y-4,8,8)] fill];
        if(i==0 && (self.dragging||fabs(y-actual)>3)){
            double dy=y+25>NSMaxY(r[i])?y-24:y+5;
            [rgb(0x0b111b) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x+5,dy,127,19) xRadius:4 yRadius:4]fill];
            label([NSString stringWithFormat:@"Guide    %.1f m",3360*self.guide],x+12,dy+2,12,0xffce65);
        }
    }
}
@end
@interface App:NSObject<NSApplicationDelegate>{
    NSWindow *window;
    Canvas *canvas;
    NSSlider *slider;
    NSButton *play,*live,*loop,*contrast;
    NSSegmentedControl *views,*speed;
    NSTimer *timer;
    NSMutableArray<NSData*> *frames;
    NSArray<NSData*> *recording;
    BOOL playing,running;
    std::atomic<bool> stop;
}
@end
@implementation App
-(BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender{return YES;}
-(void)show:(int)i{
    if(!frames.count)return;
    i=std::clamp(i,0,int(frames.count)-1);
    slider.maxValue=std::max(1,int(frames.count)-1);
    slider.intValue=i;
    canvas.index=i;canvas.snapshotData=frames[i];canvas.needsDisplay=YES;
}
-(void)toggle:(id)sender{playing=!playing;play.title=playing?@"Pause":@"Play";}
-(void)changeRate:(id)sender{
    const double fps[]={4,8,15};
    [timer invalidate];
    timer=[NSTimer scheduledTimerWithTimeInterval:1./fps[speed.selectedSegment] target:self selector:@selector(tick:) userInfo:nil repeats:YES];
}
-(void)guideToggle:(NSButton*)button{
    canvas.showGuide=button.state==NSControlStateValueOn;
    [window invalidateCursorRectsForView:canvas];canvas.needsDisplay=YES;
}
-(void)selectView:(id)sender{
    [window invalidateCursorRectsForView:canvas];
    canvas.mode=int(views.selectedSegment);contrast.enabled=canvas.mode!=4 && canvas.mode!=1;canvas.needsDisplay=YES;
}
-(void)selectLoop:(id)sender{
    if(loop.state==NSControlStateValueOn)[self show:80];
}
-(void)seek:(id)sender{
    if(slider.intValue<80||slider.intValue>180)loop.state=NSControlStateValueOff;
    if(playing)[self toggle:nil];[self show:slider.intValue];}
-(void)tick:(id)sender{
    if(!playing||!frames.count)return;
    int i=slider.intValue+1;
    if(i>=int(frames.count)&&running)return;
    if(!running && loop.state==NSControlStateValueOn && i>180)i=80;
    [self show:i%frames.count];
}
-(void)contrast:(NSButton*)sender{canvas.anomaly=sender.state==NSControlStateValueOn;canvas.needsDisplay=YES;}
-(void)simulate:(id)sender{
    if(running){stop=true;live.enabled=NO;return;}
    if(frames.count && frames.firstObject!=recording.firstObject && recording.count){
        frames=[recording mutableCopy];[self show:0];loop.enabled=frames.count>=181;live.title=@"Run Metal";return;
    }
    loop.state=NSControlStateValueOff;loop.enabled=NO;
    running=YES;stop=false;live.title=@"Stop";
    if(!playing)[self toggle:nil];
    frames=[NSMutableArray array];
    NSString *path=[NSBundle.mainBundle pathForResource:@"all" ofType:@"metal"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        @autoreleasepool{
            NSString *failure=nil;
            try{
                Sim sim(path);
                integrate(sim,7200,[self](const Snapshot &s){
                    NSData *data=[NSData dataWithBytes:&s length:sizeof s];
                    dispatch_async(dispatch_get_main_queue(),^{
                        [self->frames addObject:data];
                        if(self->frames.count==1)[self show:0];
                        if(getenv("RF01_TEST")&&self->frames.count==2){
                            [self show:1];
                            auto f=(const Snapshot*)data.bytes;
                            printf("UI playback, seek, contrast and live Metal at t=%.0f, LWP=%.4f\n",f->t,f->mean);
                            exit(f->t==30 && f->mean>0 ? 0:15);
                        }
                        self->slider.maxValue=std::max(1,int(self->frames.count)-1);
                    });
                    return !self->stop.load();
                });
            }catch(const std::exception &e){failure=[NSString stringWithUTF8String:e.what()];}
            dispatch_async(dispatch_get_main_queue(),^{
                self->running=NO;self->live.enabled=YES;self->loop.enabled=self->frames.count>=181;
                self->live.title=self->recording.count?@"Replay saved":@"Run Metal";
                if(failure){
                    if(getenv("RF01_TEST")){NSLog(@"%@",failure);exit(16);}
                    NSAlert *a=[NSAlert new];a.messageText=failure;[a runModal];
                    self->frames=[self->recording mutableCopy];[self show:0];self->live.title=@"Run Metal";
                }
            });
        }
    });
}
-(void)applicationDidFinishLaunching:(NSNotification*)note{
    frames=[NSMutableArray array];
    NSString *file=[NSBundle.mainBundle pathForResource:@"spin" ofType:@"bin"];
    NSData *data=file?[NSData dataWithContentsOfFile:file]:nil;
    for(size_t i=0;i+sizeof(Snapshot)<=data.length;i+=sizeof(Snapshot))
        [frames addObject:[data subdataWithRange:NSMakeRange(i,sizeof(Snapshot))]];
    recording=[frames copy];
    NSString *fine=[NSBundle.mainBundle pathForResource:@"fine" ofType:@"bin"];
    NSData *detail=fine?[NSData dataWithContentsOfFile:fine options:NSDataReadingMappedIfSafe error:nil]:nil;
    if(!frames.count || detail.length!=frames.count*sizeof(Fine))detail=nil;
    for(NSUInteger i=0;detail && i<frames.count;i++)
        if(((const Fine*)detail.bytes)[i].t!=((const Snapshot*)frames[i].bytes)->t)detail=nil;
    NSRect rect=NSMakeRect(0,0,1160,720);
    window=[[NSWindow alloc] initWithContentRect:rect styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable|NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    window.title=N==192?@"RF01   •   Inversion cooling":detail?@"RF01   •   Resolution comparison":@"RF01   •   Stratocumulus";
    window.contentMinSize=NSMakeSize(960,630);
    window.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    canvas=[[Canvas alloc]initWithFrame:rect];window.contentView=canvas;
    play=[NSButton buttonWithTitle:@"Play" target:self action:@selector(toggle:)];
    play.frame=NSMakeRect(22,13,85,32);[canvas addSubview:play];
    slider=[NSSlider sliderWithValue:0 minValue:0 maxValue:1 target:self action:@selector(seek:)];
    slider.frame=NSMakeRect(120,18,745,22);slider.autoresizingMask=NSViewWidthSizable;[canvas addSubview:slider];
    contrast=[NSButton checkboxWithTitle:@"Departure" target:self action:@selector(contrast:)];
    contrast.frame=NSMakeRect(885,16,112,26);contrast.autoresizingMask=NSViewMinXMargin;[canvas addSubview:contrast];
    live=[NSButton buttonWithTitle:@"Run Metal" target:self action:@selector(simulate:)];
    live.frame=NSMakeRect(1000,13,140,32);live.autoresizingMask=NSViewMinXMargin;[canvas addSubview:live];
    canvas.detail=detail;
    auto guide=[NSButton checkboxWithTitle:@"Guide" target:self action:@selector(guideToggle:)];
    guide.frame=NSMakeRect(642,rect.size.height-34,80,26);
    guide.autoresizingMask=NSViewMinYMargin;
    guide.toolTip=@"Drag on a map. Double-click to return to the saved section (teal marks). The recorded slice stays fixed.";
    guide.state=NSControlStateValueOn;canvas.guide=savedY;canvas.showGuide=YES;
    [canvas addSubview:guide];
    referenceDir=[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"reference"];
    BOOL hasRef=[[NSFileManager defaultManager]fileExistsAtPath:[referenceDir stringByAppendingPathComponent:@"0100.png"]];
    NSMutableArray *labels=[@[@"Water path",@"Sections",N==192?@"Original":@"35 m",N==192?@"Cooling":@"17.5 m"] mutableCopy];
    if(hasRef)[labels addObject:@"PyCLES"];
    views=[NSSegmentedControl segmentedControlWithLabels:labels
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(selectView:)];
    views.frame=NSMakeRect(26,rect.size.height-34,440,26);
    views.autoresizingMask=NSViewMinYMargin;views.selectedSegment=0;
    views.hidden=!detail;[canvas addSubview:views];
    loop=[NSButton checkboxWithTitle:@"Loop 40–90 min" target:self action:@selector(selectLoop:)];
    loop.frame=NSMakeRect(485,rect.size.height-34,160,26);
    loop.autoresizingMask=NSViewMinYMargin;loop.enabled=frames.count>=181;[canvas addSubview:loop];
    if(detail){
        if(loop.enabled)loop.state=NSControlStateValueOn;
        if(hasRef){views.selectedSegment=4;[self selectView:nil];}
    }
    live.toolTip=N==192?@"Rerun the original 17.5 m solver alongside the saved cooling experiment":@"Run the 35 m solver alongside the saved 17.5 m simulation";
    [window center];[window makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];
    speed=[NSSegmentedControl segmentedControlWithLabels:@[@"4 fps",@"8 fps",@"15 fps"]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(changeRate:)];
    speed.frame=NSMakeRect(rect.size.width-230,rect.size.height-34,204,26);
    speed.autoresizingMask=NSViewMinYMargin|NSViewMinXMargin;
    speed.selectedSegment=1;
    speed.toolTip=@"15 fps plays the reference at its recorded speed";
    [canvas addSubview:speed];[self changeRate:nil];
    if(getenv("RF01_TEST")){
        if(frames.count<2)exit(11);
        NSRect maps[3];int n=[canvas maps:maps];
        [canvas place:NSMakePoint(NSMidX(maps[n-1]),NSMinY(maps[0])+.25*NSHeight(maps[0])) reset:NO];
        if(fabs(canvas.guide-.25)>.0001)exit(22);
        [canvas place:NSMakePoint(0,-50) reset:NO];
        if(canvas.guide!=0)exit(23);
        [canvas place:NSMakePoint(NSMidX(maps[0]),NSMidY(maps[0])) reset:YES];
        if(canvas.guide!=savedY||canvas.dragging)exit(24);
        printf("Guide placement, drag and reset passed\n");
        [self show:0];[self toggle:nil];[self tick:nil];
        if(slider.intValue!=1)exit(12);
        slider.intValue=int(frames.count)-1;[self seek:nil];
        if(playing||canvas.snapshotData!=frames.lastObject)exit(13);
        contrast.state=NSControlStateValueOn;[self contrast:contrast];
        if(!canvas.anomaly)exit(14);
        if(getenv("RF01_PAIR")){
            if(!canvas.detail || !loop.enabled)exit(17);
            if(getenv("RF01_REFERENCE")){
                if(canvas.mode!=4 || views.segmentCount!=5)exit(19);
                for(int i=0;i<=100;i++){
                    auto path=[referenceDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%04d.png",i]];
                    if(![[NSImage alloc]initWithContentsOfFile:path].valid)exit(20);
                }
                speed.selectedSegment=2;[self changeRate:nil];
                if(fabs(timer.timeInterval-1./15)>.00001)exit(21);
            }
            for(int i=0;i<views.segmentCount;i++){
                views.selectedSegment=i;[self selectView:nil];[canvas display];
            }
            loop.state=NSControlStateValueOn;[self show:180];[self toggle:nil];[self tick:nil];
            if(canvas.index!=80)exit(18);
            printf("Comparison and 40-90 loop passed\n");
        }
        [canvas display];
        [self simulate:nil];
        return;
    }
    if(frames.count){[self show:loop.state==NSControlStateValueOn?80:int(frames.count/2)];[self toggle:nil];}
    else [self simulate:nil];
}
@end

int main(int argc,char **argv){@autoreleasepool{
    [NSApplication sharedApplication];
    if(argc==3||argc==5||argc==6){
        if(argc==6)referenceDir=@(argv[5]);
        NSData *data=[NSData dataWithContentsOfFile:@(argv[1])];
        if(!data.length||data.length%sizeof(Snapshot))return 2;
        NSData *fine=argc>=5?[NSData dataWithContentsOfFile:@(argv[3])]:nil;
        if(argc>=5 && fine.length!=data.length/sizeof(Snapshot)*sizeof(Fine))return 4;
        for(size_t i=0;i<data.length/sizeof(Snapshot);i++){@autoreleasepool{
            if(argc==6 && data.length>=181*sizeof(Snapshot) && (i<80||i>180))continue;
            int width=argc==6?1600:1160;
            auto bmp=bitmap(width,720);
            [NSGraphicsContext saveGraphicsState];
            NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:bmp];
            auto &s=((const Snapshot*)data.bytes)[i];
            if(fine){
                auto &f=((const Fine*)fine.bytes)[i];
                if(s.t!=f.t)return 5;
                compareFrames(s,f,NSMakeSize(width,720),atoi(argv[4]),false);
            }else draw(s,NSMakeSize(1160,720),false);
            [NSGraphicsContext restoreGraphicsState];
            NSString *path=[NSString stringWithFormat:@"%@/%04lu.png",@(argv[2]),i];
            if(![[bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES])return 3;
        }}
        return 0;
    }
    App *app=[App new];NSApp.delegate=app;[NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    NSMenu *menu=[NSMenu new];NSMenuItem *item=[NSMenuItem new];[menu addItem:item];
    item.submenu=[NSMenu new];[item.submenu addItemWithTitle:@"Quit RF01" action:@selector(terminate:) keyEquivalent:@"q"];
    NSApp.mainMenu=menu;[NSApp run];
}}
