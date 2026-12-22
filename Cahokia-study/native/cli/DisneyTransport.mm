#include "NetworkVolume.hpp"
#include "HeroVolume.hpp"
#include "ResourcePaths.hpp"
#include "Sparse.hpp"
#import <Foundation/Foundation.h>
#include <charconv>
#include <chrono>
#include <cstdlib>
#include <array>
#include <fstream>
#include <string_view>
#include <iostream>
static unsigned sampleCount(std::string_view arg) {
    unsigned n = 0;
    auto end = arg.data() + arg.size();
    auto result = std::from_chars(arg.data(), end, n);
    if (result.ec != std::errc{} || result.ptr != end || n == 0 || n > 65536)
        throw std::runtime_error("Expected 1 to 65536 samples per pixel");
    return n;
}
// One upload and a warm-up outside the timer. Each timed call includes
// pipeline setup, majorant construction, path tracing and accumulation.
// Only complete batches before the deadline count. Write files afterwards.
static void benchmark(cloud::Renderer &gpu, const std::string &dir, unsigned seconds, bool spatial) {
    using Clock = std::chrono::steady_clock;
    const std::vector<std::string> modes = spatial
        ? std::vector<std::string>{"classic", "spatial"}
        : std::vector<std::string>{"classic", "guide", "short", "ratio", "both"};
    setenv("CAHOKIA_SAMPLING", "classic", 1);
    std::ofstream log(dir + "/timing.csv");
    log.exceptions(std::ios::badbit | std::ios::failbit);
    log << "trial,mode,budget_s,spp,last_batch_s,elapsed_s\n";
    gpu.studioPath(8, [](unsigned, const cloud::Image &) {});
    for (int trial = 0; trial < 2; ++trial) {
        for (size_t j = 0; j < modes.size(); ++j) @autoreleasepool {
            // Reverse the second pass to mitigate order and thermal effects.
            std::string mode = modes[trial ? modes.size()-1-j : j];
            setenv("CAHOKIA_SAMPLING", mode.c_str(), 1);
            unsigned count = 0;
            double last = 0;
            cloud::Image frame{};
            auto start = Clock::now();
            auto elapsed = [&] { return std::chrono::duration<double>(Clock::now()-start).count(); };
            auto capture = [&](unsigned spp, const cloud::Image &image) {
                double t = elapsed();
                if (t <= seconds) {
                    frame = image;
                    count = spp;
                    last = t;
                }
            };
            // Disjoint sample ranges from the saved 1024 spp reference.
            gpu.studioPath(30000, capture, true, 2048 + 30000 * trial,
                           [&] { return elapsed() >= seconds; });
            double wall = elapsed();
            if (!count || count == 30000)
                throw std::runtime_error("Choose a budget between one batch and 30000 spp");
            frame.write(dir + "/" + mode + "-" + std::to_string(trial));
            log << trial << ',' << mode << ',' << seconds << ',' << count << ','
                << last << ',' << wall << std::endl;
        }
    }
}

// Viewer benchmark. Keep graph construction, file I/O and pipeline warmup
// outside the timer. Both paths include sky fill and rebuilding flight bounds.
static void benchmarkViewer(const std::string &dir, const std::string &hero, unsigned seconds, const std::string &variant) {
    bool compareSparse = !variant.empty();
    using Clock = std::chrono::steady_clock;
    setenv("CAHOKIA_SAMPLING", "classic", 1);
    cloud::Renderer dense(cloud::resourceDirectory()), sparse(cloud::resourceDirectory());
    cloud::SparseCache graph;
    cloud::GridInfo info;
    auto binding = cloud::graphVolume(graph, hero, info, [] { return false; });
    sparse.bindSparse(binding);
    graph.current.reset(); // retain only the final atlas for this comparison
    if (!compareSparse) dense.upload(cloud::heroVolume(hero));
    std::ofstream log(dir + "/timing.csv");
    log.exceptions(std::ios::badbit | std::ios::failbit);
    log << "mode,trial,seconds,spp,last_batch_s,elapsed_s,density_bytes\n";
    cloud::View view{512};
    view.samples = 4;
    // Only warm the classic kernels. All guide data is local to trace().
    if (!compareSparse) dense.trace(view, [](unsigned, const cloud::Image &) {});
    sparse.trace(view, [](unsigned, const cloud::Image &) {});
    for (unsigned trial = 0; trial < (compareSparse ? 4u : 3u); ++trial) {
        for (unsigned k = 0; k < 2; ++k) @autoreleasepool {
            bool second = (k + trial) % 2;
            bool useAtlas = compareSparse || second;
            auto &gpu = useAtlas ? sparse : dense;
            std::string name = useAtlas ? "sparse" : "dense";
            if (compareSparse) {
                name = second ? variant : "classic";
                setenv("CAHOKIA_SAMPLING", name.c_str(), 1);
            }
            size_t bytes = useAtlas ? binding.atlas.allocatedSize + binding.pages.allocatedSize
                                    : gpu.allocatedBytes() - view.width*(view.width*5/8)*16;
            bool reference = !compareSparse && trial == 2;
            view.samples = reference ? 384 : 4096;
            unsigned done = 0;
            double last = 0;
            cloud::Image saved{}, pilot{}, matched{};
            auto start = Clock::now();
            auto elapsed = [&] { return std::chrono::duration<double>(Clock::now()-start).count(); };
            view.cancelled = [&] { return !reference && elapsed() >= seconds; };
            gpu.trace(view, [&](unsigned spp, const cloud::Image &image) {
                double t = elapsed();
                if ((reference && spp == view.samples) || (!reference && t <= seconds)) {
                    if (variant=="deep" && spp == 8) pilot = image;
                    if (compareSparse && spp == 128) matched = image;
                    saved = image;
                    done = spp;
                    last = t;
                }
            }, (trial + (compareSparse ? 4 : 0)) * 8192);
            double wall = elapsed();
            if (!done || (!reference && done == view.samples))
                throw std::runtime_error("Budget outside supported range");
            log << name << ',' << trial << ',' << (reference ? 0 : seconds) << ',' << done
                << ',' << last << ',' << wall << ',' << bytes << std::endl;
            auto stem = dir + "/" + name + "-" + std::to_string(trial);
            saved.write(stem);
            if (!pilot.pixels.empty()) pilot.write(stem+"-pilot");
            if (!matched.pixels.empty()) matched.write(stem+"-128");
        }
    }
}

int commandDisneyTransport(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 3 || argc > 5)
            return 2;
        try {
            cloud::Renderer gpu(cloud::resourceDirectory());
            std::string dir = argv[2];
            const std::string mode = argv[1];
            if (mode == "--variance" && argc == 5) {
                setenv("CAHOKIA_SAMPLING", "classic", 1);
                cloud::SparseCache cache;
                cloud::GridInfo info;
                gpu.bindSparse(cloud::graphVolume(cache, argv[3], info, [] { return false; }));
                cache.current.reset();
                cloud::View view{512};
                view.samples = sampleCount(argv[4]);
                view.varianceDir = dir;
                gpu.trace(view, [](unsigned n, const cloud::Image &) {
                    if (n%32 == 0) std::cout << n << " paired spp" << std::endl;
                }).write(dir + "/full");
                return 0;
            }
            if ((mode == "--timed-viewer" || mode == "--timed-deep" || mode == "--timed-diffusion") && argc == 5) {
                benchmarkViewer(dir, argv[3], sampleCount(argv[4]),
                    mode=="--timed-viewer" ? "" : mode.substr(8));
                return 0;
            }
            if (mode == "--hero" || mode == "--timed-hero" || mode == "--timed-spatial") {
                if (argc != 5)
                    throw std::runtime_error("Use --hero OUT HERO_CLOUD.vdb SAMPLES or "
                                             "--timed-spatial OUT HERO_CLOUD.vdb SECONDS");
                auto v = cloud::heroVolume(argv[3]);
                // Match the Disney preview's horizontal window. Keep the same
                // native crop and uniform scale for both studio renderers.
                v.grid.spacing = .416666667 * (1225. / 736.) * 4 / 1.62 * 800 / v.grid.nx;
                gpu.upload(std::move(v));
                if (mode != "--hero") {
                    benchmark(gpu, dir, sampleCount(argv[4]), mode == "--timed-spatial");
                    return 0;
                }
                cloud::View view{666};
                view.transport = 4;
                gpu.draw(view).write(dir + "/studio");
                gpu.studioPath(sampleCount(argv[4]),
                               [&](unsigned n, const cloud::Image &image) {
                                   if (n%64==0 || n==8) image.write(dir + "/path");
                                   std::cout << n << " spp" << std::endl;
                               }).write(dir + "/path");
                return 0;
            }
            const bool trace = mode == "--path" || mode == "--path-no-ground";
            if (mode == "--studio" || trace) {
                // Load the exported half-VDB preview without rebuilding it.
                std::ifstream file(dir + "/density.vol", std::ios::binary);
                cloud::Grid g{800, 500, 602, .416666667 * (1225. / 736.) * 4 / 1.62};
                cloud::Volume v{g, std::vector<float>(g.count())};
                file.seekg(48);
                if (!file.read((char *)v.density.data(), 4 * g.count()))
                    return 3;
                gpu.upload(std::move(v));
                if (trace) {
                    const bool ground = mode == "--path";
                    const auto output = dir + (ground ? "/path" : "/path-no-ground");
                    gpu.studioPath(argc == 4 ? sampleCount(argv[3]) : 512,
                                   [&](unsigned n, const cloud::Image &image) {
                                       double indirect = 0, L = 0;
                                       for (auto pixel : image.pixels) {
                                           indirect += pixel[3];
                                           L += pixel[1];
                                       }
                                       std::cout << n << " spp, green " << L / image.pixels.size()
                                                 << " indirect " << indirect / image.pixels.size()
                                                 << std::endl;
                                       if (n % 32 == 0 || n == 8)
                                           image.write(output);
                                   }, ground)
                        .write(output);
                    return 0;
                }
                cloud::View view{666};
                view.transport = 4;
                gpu.draw(view).write(dir + "/studio");
                return 0;
            }
            auto result = network::render(argv[1], true, gpu, dir);
            result.shaded.write(dir + "/viewer");
            for (int mode = 1; mode <= 3; mode++) {
                cloud::View v{800};
                v.transport = mode;
                auto image = gpu.draw(v);
                std::ofstream f(dir + "/metal" + std::to_string(mode) + ".rgba", std::ios::binary);
                f.write((char *)image.pixels.data(), image.pixels.size() * sizeof(image.pixels[0]));
                f.close();
                if (!f)
                    throw std::runtime_error("Failed to write transport pass");
            }
        } catch (const std::exception &e) {
            std::cerr << e.what() << "\n";
            return 1;
        }
    }
    return 0;
}
