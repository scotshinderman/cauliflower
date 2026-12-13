#include "Volume.hpp"
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>

int main(int argc,char **argv) {
    try {
        if(argc!=4) throw std::runtime_error("usage: liquid_render DIRECTORY FIRST LAST");
        std::filesystem::path dir(argv[1]);
        for(int frame=std::stoi(argv[2]);frame<=std::stoi(argv[3]);++frame) {
            std::string suffix=std::to_string(frame);
            auto path=dir/("liquid-"+suffix+".f32");
            auto bytes=std::filesystem::file_size(path);
            unsigned n=std::lround(std::cbrt(bytes/sizeof(float)));
            if((n!=96 && n!=192) || n*n*n*sizeof(float)!=bytes) throw std::runtime_error("invalid volume");
            float dx=1536.f/n;
            Volume v={{n,n,n},{640,0,320},{dx,dx,dx},{}};
            v.density.resize(n*n*n);
            std::ifstream input(path,std::ios::binary);
            input.read(reinterpret_cast<char*>(v.density.data()),bytes);
            if(!input) throw std::runtime_error("incomplete liquid frame");
            for(auto &q:v.density) {
                if(!std::isfinite(q) || q<0) throw std::runtime_error("invalid liquid");
                q*=12.f;
            }
            render(v,(dir/("raw-"+suffix+".pfm")).c_str(),9);
            render(v,(dir/("side-"+suffix+".pfm")).c_str(),10);
            render(v,(dir/("scatter-"+suffix+".pfm")).c_str(),9,0,true);
        }
        return 0;
    } catch(const std::exception &e) {
        std::cerr<<e.what()<<"\n";
        return 1;
    }
}
