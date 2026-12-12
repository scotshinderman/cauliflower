#import <Foundation/Foundation.h>
#include "Volume.hpp"
#include <iostream>
int main(int argc,char **argv) { @autoreleasepool {
    if(argc!=3) { std::cerr<<"usage: cloud_render disney.vdb frame.pfm\n"; return 2; }
    try { render(loadVolume(argv[1]),argv[2]); }
    catch(const std::exception &e) { std::cerr<<e.what()<<"\n"; return 1; }
    return 0;
} }
