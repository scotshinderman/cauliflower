#include "CommandLine.hpp"
#include <cstring>
#include <iostream>
#include <string_view>

namespace {
struct Command {
    std::string_view name;
    int (*run)(int, char **);
};

constexpr Command commands[] = {
    {"assembly-render", commandAssemblyRender},
    {"test", commandCoreTests},
    {"verify", commandVerify},
    {"shape-generate", commandShapeGenerate},
    {"shape-probe", commandShapeProbe},
    {"mountain", commandMountain},
    {"billowy", commandBillowy},
    {"billowy-preview", commandBillowyPreview},
    {"sites", commandSites},
    {"first-pass", commandFirstPass},
    {"octave", commandOctave},
    {"warp", commandWarp},
    {"flow", commandFlow},
    {"difference", commandDifference},
    {"hero", commandHero},
    {"hero-measure", commandHeroMeasure},
    {"seed-noise", commandSeedNoise},
    {"disney-transport", commandDisneyTransport},
    {"hero-thermo", commandHeroThermo},
    {"hero-minute", commandHeroMinute},
    {"shoulder", commandShoulder},
    {"animate", commandAnimate},
    {"sparse-preview", commandSparsePreview},
    {"fit", commandFit},
};

void usage(std::ostream &out, const char *program) {
    out << "Usage: " << program << " <command> [arguments]\n"
        << "Commands:";
    for (const auto &command : commands)
        out << " " << command.name;
    out << "\n";
}

const Command *findCommand(std::string_view name) {
    for (const auto &command : commands)
        if (command.name == name)
            return &command;
    return nullptr;
}
} // namespace

int cahokiaRunCommand(const char *name, int argc, char **argv) {
    if (const auto *command = findCommand(name))
        return command->run(argc, argv);
    std::cerr << "Unknown Cahokia command: " << name << "\n";
    return 2;
}

int cahokiaCommandLine(int argc, char **argv) {
    if (argc < 2) {
        usage(std::cerr, argv[0]);
        return 2;
    }
    if (std::strcmp(argv[1], "help") == 0 || std::strcmp(argv[1], "--help") == 0) {
        usage(std::cout, argv[0]);
        return 0;
    }
    if (const auto *command = findCommand(argv[1]))
        return command->run(argc - 1, argv + 1);
    std::cerr << "Unknown Cahokia command: " << argv[1] << "\n";
    usage(std::cerr, argv[0]);
    return 2;
}
