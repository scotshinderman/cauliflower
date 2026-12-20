// One-time local calibration using public HDK noise derivatives. Does not
// read the input cloud or any of the comparison points.
#include <UT/UT_PNoise.h>
#include <array>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <map>
#include <stdexcept>

constexpr int N=8192;
using Gradient=std::array<float,9>;
Gradient sample(int x,int y,int z){
    float value[3];
    Gradient g{};
    UT_PNoise::at3D(value,g.data(),g.data()+3,g.data()+6,float(x),float(y),float(z));
    return g;
}
int main(int argc,char**argv){
    try{
        if(argc!=2)throw std::runtime_error("export_flow basis.bin");
        UT_PNoise::initNoise();
        std::map<Gradient,int> index;
        for(int x=0;x<N;x++)index.emplace(sample(x,0,0),x);
        if(index.size()!=N)throw std::runtime_error("Unexpected gradient period");

        // Each independent Y translation doubles the set of lattice gradients.
        // Assign a bit for each translation to get 13-bit coordinates. The
        // labels need only be consistent across axes, not match an SDK seed.
        std::array<int,N> xCoord{},label{};
        label.fill(-1);label[0]=0;
        int size=1;
        for(int y=1;y<N && size<N;y++){
            if(label[index.at(sample(0,y,0))]>=0)continue;
            for(int k=0;k<size;k++){
                int x=index.at(sample(xCoord[k],y,0));
                if(label[x]>=0)throw std::runtime_error("Overlapping translation");
                xCoord[size+k]=x;
                label[x]=size+k;
            }
            size*=2;
        }
        if(size!=N)throw std::runtime_error("Incomplete basis");
        uint16_t axis[3][N];
        Gradient gradient[N];
        for(int i=0;i<N;i++){
            axis[0][i]=label[i];
            axis[1][i]=label[index.at(sample(0,i,0))];
            axis[2][i]=label[index.at(sample(0,0,i))];
            gradient[i]=sample(xCoord[i],0,0);
        }
        for(int i=0;i<N;i++){
            int x=i,y=(i*73+141)&(N-1),z=(i*251+22)&(N-1);
            if(gradient[axis[0][x]^axis[1][y]^axis[2][z]]!=sample(x,y,z))
                throw std::runtime_error("Mixed-axis check failed");
        }
        std::ofstream out(argv[1],std::ios::binary);
        out.write("FLOW3D01",8);
        out.write(reinterpret_cast<char*>(axis),sizeof axis);
        out.write(reinterpret_cast<char*>(gradient),sizeof gradient);
        out.close();
        if(!out)throw std::runtime_error("Write failed");
        std::cout<<N<<" mixed-axis checks passed\n";
    }catch(const std::exception& e){std::cerr<<e.what()<<"\n";return 1;}
}
