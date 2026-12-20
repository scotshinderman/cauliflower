// Headless driver for the same 192-wide BOMEX case as the app.
#include "Checkpoint.hpp"
#include "integrate.hpp"
#include "Recording.hpp"
#include "profiles.hpp"
#include <filesystem>
namespace fs = std::filesystem;
int main(int argc,char **argv) {
 @autoreleasepool {
  try {
    const bool calm = getenv("BOMEX_CALM") != nullptr;
    const int interval = calm ? 10 : 30;
    const double extent = calm ? 3200. : 6400.;
    if (calm && argc == 4) throw std::runtime_error("Calm runs start from the sounding");
    RunConfig c;
    if(argc==4)c=rfio::inspect(@(argv[3]));
    if(c.width!=192 || (c.restart && !c.bomex))throw std::runtime_error("Expected fine BOMEX checkpoint");
    MTLCompileOptions *opts=[MTLCompileOptions new];
    opts.preprocessorMacros=@{@"BOMEX":@1,@"RF_N":@(N),@"RF_NOISE":@(2*c.amplitude)};
    if (calm) {
        NSMutableDictionary *defs=[opts.preprocessorMacros mutableCopy];
        defs[@"BOMEX_CALM"]=@1;
        opts.preprocessorMacros=defs;
    }
    Sim s(@"all.metal", opts, true);
    s.test();
    if(!c.restart)s.verify(extent);
    if(argc==1){
        s.init(0);
        s.step(1);
        s.check();
        auto a=(float *)s.a.contents;
        double avg=0;
        for(int i=0;i<H;i++)avg+=a[2*i+1];
        if(fabs(9+avg/H-16.99846)>.001)throw std::runtime_error("BOMEX surface water budget");
        return 0;
    }
    if(argc<3||argc>4) throw std::runtime_error("bomex END_MINUTES NEW_DIRECTORY [CHECKPOINT]");
    c.minutes=atoi(argv[1]); c.bomex=true; c.sparse=false; c.checkpoint=1800;
    c.directory=@(argv[2]);
    if(c.end()<=c.resume || c.minutes>1440 || !fs::create_directory(argv[2]))
        throw std::runtime_error("Use a later end time and a new directory");
    if(c.restart)restore(s,c);
    auto dir=fs::path(argv[2]);
    std::ofstream plots(dir/"plots.bin",std::ios::binary);
    plots.exceptions(std::ios::badbit|std::ios::failbit);
    FILE *prof=fopen((dir/"profiles.csv").c_str(),"w");
    if(!prof)throw std::runtime_error("Cannot open profiles");
    NSDictionary *meta=@{@"case":@"BOMEX",@"width":@(N),@"dx_m":@(extent/N),@"wind_factor":@(calm ? .16 : 1.),@"dz_m":@10,
                         @"interval_s":@(interval),@"density_file":@"lzfse",@"end_s":@(c.end()),@"resume_s":@(c.resume)};
    writeData([NSJSONSerialization dataWithJSONObject:meta options:0 error:nil], [c.directory stringByAppendingPathComponent:@"run.json"]);
    auto start=std::chrono::steady_clock::now();
    integrate(s,c.end(),[&](const Snapshot &f){
        int t=int(f.t);
        plots.write((const char *)&f,sizeof f).flush();
        if(t%300==0)profiles(prof,s,f);
        auto prefix=[c.directory stringByAppendingPathComponent:[NSString stringWithFormat:@"%d",t]];
        if(!calm && t && t%1800==0)checkpoint(s,c,t,[prefix stringByAppendingPathExtension:@"rf01"]);
        writeData(captureLive(s,c,t),[prefix stringByAppendingPathExtension:@"lzfse"]);
        int count=0;
        for(float lwp:f.path)if(lwp>1)count++;
        printf("%d LWP %.4f cover %.4f peak_w %.3f div %.2g wall %.1f\n",t,f.mean,double(count)/H,f.peak,s.div,
            std::chrono::duration<double>(std::chrono::steady_clock::now()-start).count());
        fflush(stdout);
        return true;
    },c.dt,c.cfl,{},c.resume,c.restart!=nil,[&](int t){return std::min(c.end(),t+interval);});
    fclose(prof);
  } catch(const std::exception &e){fprintf(stderr,"%s\n",e.what());return 1;}
 }
}
