// Label face-connected liquid in physical space. Horizontal neighbors wrap,
// vertical neighbors stop at the lids. Track by largest shared volume between
// consecutive snapshots. Splits and mergers keep only the strongest match.
#include "Commands.hpp"
#include "DensityIO.hpp"
#include <algorithm>
#include <stdexcept>
#include <vector>
#include <map>
#include <set>
#include <cmath>
#include <cstdio>
namespace {
struct Cell { int x,y,z; };
struct Body {
    double x=0,y=0,z=0,m=0;
    int x0=0,x1=0,y0=0,y1=0,z0=0,z1=0, count=0,columns=0;
    int id=0;
};
struct Match {int overlap,body,old;};
}
int commandClouds(int argc, char **argv) {
    if(argc<4 || argc>5) throw std::runtime_error("RF01 clouds BATCH FIRST_SECOND LAST_SECOND [G_PER_M3]");
    @autoreleasepool {
        NSString *dir=@(argv[1]);
        NSData *json=[NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"run.json"]];
        NSDictionary *meta=json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:nil] : nil;
        int n=[meta[@"width"] intValue], step=[meta[@"interval_s"] intValue];
        if(n!=192 || step<=0)return 3;
        double dx=[meta[@"dx_m"] doubleValue],dz=[meta[@"dz_m"] doubleValue],limit=argc==5?atof(argv[4]):.01;
        int plane=n*n, size=plane*300, serial=0;
        std::vector<int> prev(size),now(size), column(plane);
        printf("t,id,voxels,x,y,z,mass_kg,xmin,xmax,ymin,ymax,base,top,columns\n");
        for(int t=atoi(argv[2]);t<=atoi(argv[3]);t+=step) @autoreleasepool {
            NSData *raw=readDensity([dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%d.lzfse",t]]);
            if(raw.length!=size*sizeof(float))return 4;
            auto a=(const float *)raw.bytes;
            std::vector<Body> bodies(1);
            std::vector<Match> edges;
            std::fill(now.begin(),now.end(),0);
            std::fill(column.begin(),column.end(),0);
            for(int seed=0;seed<size;seed++) {
                if(a[seed]<=limit*.001 || now[seed])continue;
                int label=int(bodies.size());
                Body b;
                b.x0=b.x1=seed%n; b.y0=b.y1=seed/n%n; b.z0=b.z1=seed/plane;
                std::map<int,int> overlap;
                std::vector<Cell> queue{{b.x0,b.y0,b.z0}};
                now[seed]=label;
                for(size_t j=0;j<queue.size();j++){
                    auto [x,y,z]=queue[j];
                    int ij=((x%n+n)%n)+n*((y%n+n)%n),i=ij+z*plane;
                    if(prev[i]) overlap[prev[i]]++;
                    if(column[ij]!=label){column[ij]=label; b.columns++;}
                    b.count++;
                    b.x+=a[i]*(x+.5); b.y+=a[i]*(y+.5); b.z+=a[i]*(z+.5); b.m+=a[i];
                    b.x0=std::min(b.x0,x);b.x1=std::max(b.x1,x);
                    b.y0=std::min(b.y0,y);b.y1=std::max(b.y1,y);
                    b.z1=std::max(b.z1,z);
                    auto add=[&](int x,int y,int z) {
                        if(z<0||z>=300)return;
                        int k=(x%n+n)%n+n*((y%n+n)%n)+z*plane;
                        if(!now[k] && a[k]>limit*.001){
                            now[k]=label;
                            queue.push_back({x,y,z});
                        }
                    };
                    add(x-1,y,z);add(x+1,y,z);add(x,y-1,z);add(x,y+1,z);
                    add(x,y,z-1);add(x,y,z+1);
                }
                bodies.push_back(b);
                for(auto [id,num]:overlap)edges.push_back({num,label,id});
            }
            std::sort(edges.begin(),edges.end(),[](auto a,auto b){return a.overlap>b.overlap;});
            std::set<int> used;
            for(auto e:edges)if(!bodies[e.body].id && used.insert(e.old).second)bodies[e.body].id=e.old;
            for(auto &b:bodies)if(b.count){
                if(!b.id)b.id=++serial;
                printf("%d,%d,%d,%.2f,%.2f,%.2f,%.3f,%.1f,%.1f,%.1f,%.1f,%.0f,%.0f,%d\n",
                    t,b.id,b.count,b.x*dx/b.m,b.y*dx/b.m,b.z*dz/b.m,b.m*dx*dx*dz,
                    b.x0*dx,(b.x1+1)*dx,b.y0*dx,(b.y1+1)*dx,b.z0*dz,(b.z1+1)*dz,b.columns);
            }
            for(int i=0;i<size;i++)prev[i]=bodies[now[i]].id;
            fflush(stdout);
        }
    }
    return 0;
}
