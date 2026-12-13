#import "Compute.hpp"
#include "Volume.hpp"
#include <filesystem>
#include <iostream>
#include <cmath>
#include <simd/simd.h>

#ifdef MODEL_VDB
void saveModel(const Volume &, const char *);
#endif

static std::vector<simd_float4> loadPoints(const char *path) {
    NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:path]];
    id rows = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![rows isKindOfClass:[NSArray class]] || ![rows count] || [rows count] > 10000)
        throw std::runtime_error("expected a JSON array of point records");
    std::vector<simd_float4> pts;
    for (NSArray *row in rows) {
        if (![row isKindOfClass:[NSArray class]] || row.count < 4)
            throw std::runtime_error("expected [x,y,z,radius]");
        simd_float4 a;
        for (int i = 0; i < 4; i++) {
            if (![row[i] isKindOfClass:[NSNumber class]])
                throw std::runtime_error("invalid point");
            a[i] = [row[i] floatValue];
            if (!std::isfinite(a[i]))
                throw std::runtime_error("nonfinite point");
        }
        if (a.w >= .15f)
            pts.push_back(a);
    }
    if (pts.empty())
        throw std::runtime_error("all radii below 1.5 voxels");
    return pts;
}
#include "Contact.hpp"
#include "Particles.hpp"
#include "ModelOptions.hpp"
#include "ModelPipeline.hpp"
#include <fstream>
using Path = std::filesystem::path;

static void seed(ModelPipeline &p, const std::vector<simd_float4> &points) {
    p.grid.dims.w = unsigned(points.size());
    auto b = p.allocate(points.size() * sizeof(simd_float4));
    memcpy(b.contents, points.data(), b.length);
    p.run(@"spheres", 1, b, p.field);
}

static void still(ModelPipeline &p, const Path &dir) {
    p.run(@"billows", 1, p.field, p.shape);
    for (unsigned w = 0; w <= 1; ++w) {
        auto v = p.read(p.density(false, w));
#ifdef MODEL_VDB
        if (w)
            saveModel(v, (dir / "combined.vdb").c_str());
#endif
        render(v, (dir / (w ? "combined.pfm" : "billows.pfm")).c_str(), 11);
    }
}

// Kernel basis IDs match Basis in Model.metal.
struct Trial {
    const char *name;
    simd_float4 params;
};
static constexpr simd_float4 hybrid = {3, 1.8f, 1.f, .42f};
static const Trial trials[] = {{"dual", {0, 1.8f, 1.f, .42f}},    {"round", {1, 1.8f, 1.f, .42f}},
                               {"box", {2, 1.8f, 1.f, .42f}},     {"hybrid", hybrid},
                               {"caps", {4, 1.8f, 1.f, .42f}},    {"broad", {4, 2.6f, 1.25f, .32f}},
                               {"tight", {4, 1.25f, .85f, .32f}}, {"turbulent", {4, 1.8f, 1.f, .9f}}};

static void wedge(ModelPipeline &p, const Path &dir, Buffer poses = nil) {
    bool moving = poses != nil;
    auto save = [&](const char *name) {
        auto v = p.read(p.density(true, p.grid.dims.w > 1));
        render(v, (dir / (std::string(name) + ".pfm")).c_str(), moving ? 12 : 11);
    };
    if (!moving) {
        p.run(@"billows", 1, p.field, p.shape);
        save("original");
    }
    for (auto &trial : trials) {
        @autoreleasepool {
            p.feedback(trial.params, moving);
            save(trial.name);
        }
    }
    if (moving) {
        p.feedback(hybrid, false);
        save("world");
        p.run(@"guideField", 4, poses, p.rest);
        p.feedback(hybrid, true);
        save("guides");
    }
}

static void animate(ModelPipeline &p, const Path &dir, Preset preset, bool compare) {
    std::vector<unsigned> roots;
    auto base = generatePoints(&roots);
    growth::Contacts contacts;
    std::ofstream trace;
    bool contact = preset.interaction == Interaction::Contact;
    if (contact) {
        trace.open(dir / "contact.csv");
        trace << "frame,active_pairs,max_shift,max_spin_rad\n";
    }

    const int sampleFrame = 45;
    for (int frame = compare ? sampleFrame : 0; frame <= (compare ? sampleFrame : 60);
         frame += preset.stride) {
        @autoreleasepool {
            auto state = preset.interaction != Interaction::None
                             ? contacts.advance(base, roots, frame, contact)
                             : growth::pose(base, roots, frame / 60.f, preset.detail >= Detail::Branch,
                                            preset.motion);
            if (contact)
                trace << frame << ',' << contacts.pairs << ',' << contacts.maxShift << ','
                      << contacts.maxTurn << std::endl;
            std::vector<simd_float4> centers;
            for (const auto &a : state)
                centers.push_back(a.current);
            seed(p, centers);
            auto poses = p.allocate(state.size() * sizeof(growth::Transform));
            memcpy(poses.contents, state.data(), poses.length);
            bool guided = preset.detail == Detail::Guided;
            p.run(guided ? @"guideField" : @"restField", 4, poses, p.rest);
            float phase = growth::ease(frame / 60.f, 0, .56f);
            simd_float4 controls = {preset.detail >= Detail::Local ? phase : 0.f, float(base.size()),
                                    preset.motion == growth::Motion::Fork ? phase : 0.f, 0};
            for (unsigned moving = preset.detail == Detail::Value ? 0 : 1; moving < 2; ++moving) {
                if (guided)
                    p.feedback(hybrid, true);
                else
                    p.run(@"movingBillows", 1, p.field, p.shape, moving, poses, controls, p.rest);
                auto v = p.read(p.density(preset.detail >= Detail::Profile));
                std::string name = (moving ? "moving-" : "fixed-") + std::to_string(frame) + ".pfm";
                render(v, (dir / (compare ? "original.pfm" : name)).c_str(), 12);
                if (compare)
                    wedge(p, dir, poses);
            }
        }
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        try {
            bool study = argc == 4 && std::string(argv[1]) == "--noise-wedge";
            if (argc != 3 && !study)
                throw std::runtime_error(
                    "usage: cloud_model --noise-wedge (points.json|bank) OUTPUT_DIRECTORY or cloud_model "
                    "(points.json|--generate|--animate|--keyframes|--simplex|--local|--branch|--profile|-"
                    "-roll|--bank|--guides|--fork|--buds|--contact) OUTPUT_DIRECTORY");
            std::string mode = argv[1];
            Path dir(argv[argc - 1]);
            bool animated =
                study ? std::string(argv[2]) == "bank" : mode.rfind("--", 0) == 0 && mode != "--generate";
            auto preset = parseAnimation(study ? "--bank" : animated ? mode : "--animate");

            std::filesystem::create_directories(dir);
            MTLCompileOptions *options = nil;
            if (preset.detail != Detail::Value) {
                options = [MTLCompileOptions new];
                options.preprocessorMacros = @{@"MODEL_SIMPLEX" : @1};
            }
            Compute gpu(@MODEL_SHADER, options);
            ModelPipeline pipeline(gpu, animated);
            if (animated)
                animate(pipeline, dir, preset, study);
            else {
                seed(pipeline, mode == "--generate" ? generatePoints() : loadPoints(argv[study ? 2 : 1]));
                if (study)
                    wedge(pipeline, dir);
                else
                    still(pipeline, dir);
            }
            return 0;
        } catch (const std::exception &e) {
            std::cerr << e.what() << "\n";
            return 1;
        }
    }
}
