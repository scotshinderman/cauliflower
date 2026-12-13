#include "integrate.hpp"
int main(int argc,char **argv){@autoreleasepool{
    Sim s(N==192?@"fine.metal":@"all.metal");s.inversion=getenv("RF01_INVERSION")!=nullptr;s.test();s.verify();
    if(argc<3)return 0;
    FILE *file=fopen(argv[2],"wb");
    if(!file)return 2;
    auto start=std::chrono::steady_clock::now();
    integrate(s,atoi(argv[1]),[&](const Snapshot &f){
        if(fwrite(&f,sizeof f,1,file)!=1)throw std::runtime_error("write failed");
        fflush(file);
        printf("%.0f %.3f %.4f %.4f %.3g %.2f\n",f.t,f.mean,f.sd,f.peak,s.div,std::chrono::duration<double>(std::chrono::steady_clock::now()-start).count());
        fflush(stdout);return true;
    });
    fclose(file);
}}
