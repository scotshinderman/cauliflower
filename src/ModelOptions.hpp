#pragma once
#include "Motion.hpp"
#include <string>
#include <stdexcept>

enum class Detail { Value, Simplex, Local, Branch, Profile, Guided };
enum class Interaction { None, Buds, Contact };
struct Preset {
    std::string flag;
    Detail detail;
    growth::Motion motion = growth::Motion::Base;
    Interaction interaction = Interaction::None;
    int stride = 1;
};

// Each detail level includes the preceding stages. Motion and contact are
// separate so that a noise comparison never changes the particle trajectories.
inline Preset parseAnimation(std::string flag) {
    using growth::Motion;
    int stride = 1;
    if (flag == "--keyframes") {
        flag = "--animate";
        stride = 15;
    }
    if (flag.size() > 5 && flag.substr(flag.size() - 5) == "-keys") {
        flag.resize(flag.size() - 5);
        stride = 15;
    }
    const Preset modes[] = {{"--animate", Detail::Value},
                            {"--simplex", Detail::Simplex},
                            {"--local", Detail::Local},
                            {"--branch", Detail::Branch},
                            {"--profile", Detail::Profile},
                            {"--roll", Detail::Profile, Motion::Roll},
                            {"--bank", Detail::Profile, Motion::Bank},
                            {"--guides", Detail::Guided, Motion::Bank},
                            {"--fork", Detail::Profile, Motion::Fork},
                            {"--buds", Detail::Profile, Motion::Bank, Interaction::Buds},
                            {"--contact", Detail::Profile, Motion::Bank, Interaction::Contact}};
    for (auto mode : modes)
        if (mode.flag == flag) {
            mode.stride = stride;
            return mode;
        }
    throw std::runtime_error("unknown animation preset " + flag);
}
