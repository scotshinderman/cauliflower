// Optional HDK utility. Write the local UT_XNoise lookup buffer once.
// This is a machine-local input, never compiled into the application.
#include <UT/UT_XNoise.h>
#include <fstream>
#include <iostream>
int main(int argc, char **argv) {
    if (argc != 2)
        return 2;
    UT_XNoise::initNoise();
    std::ofstream out(argv[1], std::ios::binary);
    out.write(static_cast<const char *>(UT_XNoise::data()), UT_XNoise::dataSize());
    out.close();
    if (!out)
        return 1;
    std::cout << UT_XNoise::dataSize() << " bytes\n";
}
