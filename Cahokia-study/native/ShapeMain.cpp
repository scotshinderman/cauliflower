#include "ShapeNative.hpp"
#include <charconv>
#include <string_view>

template <class T> T parse(std::string_view s, T lo, T hi) {
    T v;
    auto end = s.data() + s.size();
    auto result = std::from_chars(s.data(), end, v);
    if (result.ec != std::errc{} || result.ptr != end || !(v >= lo && v <= hi))
        throw std::runtime_error("Invalid shape parameter: " + std::string(s));
    return v;
}
int commandShapeGenerate(int argc, char **argv) {
    try {
        if (argc != 2 && argc != 11)
            throw std::runtime_error(
                "Cahokia shape-generate DIR [seed length width distortion offset lift min max passes]");
        shape::Settings c;
        if (argc == 11) {
            c.seed = parse(argv[2], 0, 1000000);
            c.length = parse(argv[3], .2f, 8.f);
            c.width = parse(argv[4], .1f, 2.f);
            c.distortion = parse(argv[5], 0.f, 3.f);
            c.offset = parse(argv[6], 0, 1000000);
            c.lift = parse(argv[7], 0.f, 2.f);
            c.minimum = parse(argv[8], .1f, 4.f);
            c.maximum = parse(argv[9], c.minimum, 4.f);
            c.passes = parse(argv[10], 1, 6);
        }
        std::filesystem::create_directories(argv[1]);
        shape::Native sampler{c};
        shape::generate(c, sampler, shape::Files{argv[1]});
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
    return 0;
}
