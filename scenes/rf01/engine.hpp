#import "Compute.hpp"
#include <cmath>
#include <vector>
#include <algorithm>
using Buf = id<MTLBuffer>;
#ifndef RF_N
#define RF_N 96
#endif
static_assert(RF_N == 96 || RF_N == 192 || RF_N == 384);
constexpr int N = RF_N, H = N * N, Z = 300, V = H * Z;
struct Level {
    float rho, upper, pi, p;
};
struct Engine {
    Compute gpu;
    NSMutableDictionary *states;
    id<MTLCommandBuffer> cmd;
    id<MTLComputeCommandEncoder> enc;
    Buf buf(int count = V) {
        Buf result = [gpu.device newBufferWithLength:4ull * count
                                             options:MTLResourceStorageModeShared];
        if (!result)
            throw std::runtime_error("Metal buffer allocation failed");
        return result;
    }
    Buf levels, m, p, spec, c;
    const bool bomex;
    void allocate() {
        states = [NSMutableDictionary dictionary];
        levels = buf(4 * Z);
        m = buf(4 * V);
        p = buf();
        spec = buf(2 * V);
        c = buf();
    }
    void initializeLevels() {
        if (bomex) {
            // Hydrostatic reference anchored at the BOMEX surface.
            constexpr double ps = 101500., rd = 287., cp = 1015.;
            double pi0 = pow(ps / 1e5, rd / cp), tv = 300.4 * (1 + .608 * .02245) / pi0;
            auto exner = [&](double h){return pi0 - 9.81*h/(cp*tv);};
            auto rho = [&](double h){return 1e5*pow(exner(h),cp/rd-1)/(rd*tv);};
            for(int k=0;k<Z;k++){
                double z=10*k+5, pi=exner(z);
                ((Level *)levels.contents)[k]={float(rho(z)),float(rho(z+5)),float(pi),float(1e5*pow(pi,cp/rd))};
            }
            return;
        }
        auto rho = [](double h) {
            return 101780. / (287 * 289 * 1.00549 * pow(1.0178, 287. / 1015)) *
                   pow(1 - 9.81 * h / (1015 * 289 * 1.00549 * pow(1.0178, 287. / 1015)), 1015. / 287 - 1);
        };
        for (int k = 0; k < Z; k++) {
            double z = 5 * k + 2.5, pi = pow(1.0178, 287. / 1015) - 9.81 * z / (1015 * 289 * 1.00549);
            ((Level *)levels.contents)[k] = {float(rho(z)), float(rho(z + 2.5)), float(pi),
                                             float(1e5 * pow(pi, 1015. / 287))};
        }
    }
    Engine(NSString *source, MTLCompileOptions *opts = nil, bool bm = false)
        : gpu(source, opts), bomex(bm) {
        allocate();
        initializeLevels();
    }
    explicit Engine(NSURL *libraryURL) : gpu(libraryURL), bomex(false) {
        allocate();
        initializeLevels();
    }
    void begin() {
        cmd = [gpu.queue commandBuffer];
        enc = [cmd computeCommandEncoder];
    }
    void finish() {
        [enc endEncoding];
        Compute::finish(cmd);
    }
    void run(NSString *name, int n, std::initializer_list<Buf> args, int param = 0, int width = 128) {
        if (!states[name])
            states[name] = gpu.pipeline(name);
        [enc setComputePipelineState:states[name]];
        int j = 0;
        for (Buf b : args)
            [enc setBuffer:b offset:0 atIndex:j++];
        [enc setBytes:&param length:4 atIndex:j];
        [enc dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(width, 1, 1)];
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers | MTLBarrierScopeTextures];
    }
    void project(Buf flux) {
        for (int j = 0; j < 4; j++) {
            if (j == 2)
                run(@"thomas", H, {spec, c, levels});
            run(@"horizontal", V / 3, {spec, flux, p}, j, N / 3);
        }
        run(@"correct", V, {flux, p, levels});
    }
    void test() {
        for (int i = 0; i < V; i++)
            ((float *)p.contents)[i] = 10 * sin(2 * M_PI * (i % N) / N) * cos(6 * M_PI * (i / N % N) / N) *
                                           cos(M_PI * (i / H + .5) / Z) +
                                       3 * cos(.23 * (i / H + .5));
        begin();
        run(@"known", V, {m, p, levels});
        project(m);
        run(@"measure", V, {m, p});
        finish();
        double err = 0, div = 0;
        for (int i = 0; i < V; i++) {
            auto u = (float *)m.contents + 4 * i;
            err = fmax(err, fabs(u[0] - sin(2 * M_PI * (i / N % N) / N)) + fabs(u[1]) + fabs(u[2]));
            div = fmax(div, fabs(((float *)p.contents)[i]));
            if (!std::isfinite(u[0] + u[1] + u[2] + ((float *)p.contents)[i]))
                throw std::runtime_error("nonfinite projection");
        }
        printf("max mass flux error %.6g, divergence %.6g\n", err, div);
        if (err > 1e-4 || div > 1e-5)
            throw std::runtime_error("pressure test");
    }
};
