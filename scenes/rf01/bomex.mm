// Headless driver for the same 192-wide BOMEX case as the app.
#include "Commands.hpp"
#include "Recording.hpp"
#include "integrate.hpp"
#include "profiles.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <stdexcept>
#include <string>
namespace fs = std::filesystem;
int commandBomex(int argc,char **argv) {
    Arguments args(argc,argv,{"calm","checkpoint"});
    const bool calm = args.number("calm",0);
    const int interval = calm ? 10 : 30;
    if (calm && args.has("checkpoint")) throw std::runtime_error("Calm runs start from the sounding");
    RunConfig c;
    if(args.has("checkpoint"))c=rfio::inspect(@(args.text("checkpoint").c_str()));
    if(c.width!=192 || (c.restart && !c.bomex))throw std::runtime_error("Expected fine BOMEX checkpoint");
    auto physics=Physics::tradeWind(c.width,calm);
    physics.noise=2*c.amplitude;
    Sim s(physics);
    const int N=s.N,H=s.H;
    s.test();
    if(!c.restart)s.verify();
    if(args.words.empty()){
        s.init(0);
        s.step(1);
        s.check();
        auto a=(float *)s.a.contents;
        double avg=0;
        for(int i=0;i<H;i++)avg+=a[2*i+1];
        if(fabs(9+avg/H-16.99846)>.001)throw std::runtime_error("BOMEX surface water budget");
        return 0;
    }
    if(args.words.size()!=2) throw std::runtime_error("RF01 bomex END_MINUTES NEW_DIRECTORY [checkpoint=FILE] [calm=1]");
    auto dir=fs::path(args.words[1]);
    c.minutes=std::stoi(args.words[0]); c.bomex=true; c.sparse=false; c.checkpoint=1800;
    c.directory=@(dir.c_str());
    if(c.end()<=c.resume || c.minutes>1440 || !fs::create_directory(dir))
        throw std::runtime_error("Use a later end time and a new directory");
    if(c.restart)restore(s,c);
    std::ofstream plots(dir/"plots.bin",std::ios::binary);
    plots.exceptions(std::ios::badbit|std::ios::failbit);
    FILE *prof=fopen((dir/"profiles.csv").c_str(),"w");
    if(!prof)throw std::runtime_error("Cannot open profiles");
    NSDictionary *meta=@{@"case":@"BOMEX",@"width":@(N),@"dx_m":@((calm ? 3200. : 6400.)/N),@"wind_factor":@(calm ? .16 : 1.),@"dz_m":@10,
                         @"interval_s":@(interval),@"density_file":@"lzfse",@"end_s":@(c.end()),@"resume_s":@(c.resume)};
    writeData([NSJSONSerialization dataWithJSONObject:meta options:0 error:nil], [c.directory stringByAppendingPathComponent:@"run.json"]);
    auto start=std::chrono::steady_clock::now();
    integrate(s,c.end(),[&](const Snapshot &f){
        int t=int(f.t);
        auto bytes=f.bytes();
        plots.write(bytes.data(),bytes.size()).flush();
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
    return 0;
}
