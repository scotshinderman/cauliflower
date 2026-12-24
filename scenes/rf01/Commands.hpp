#pragma once
#include <algorithm>
#include <initializer_list>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

// Words in order, with name=value settings from the allowed names kept apart.
struct Arguments {
    std::vector<std::string> words;
    std::map<std::string, std::string> settings;

    Arguments(int argc, char **argv, std::initializer_list<const char *> allowed = {}) {
        for (int i = 1; i < argc; i++) {
            std::string word = argv[i];
            auto at = word.find('=');
            std::string name = word.substr(0, at);
            if (at == std::string::npos || name.find_first_of("/.") != std::string::npos)
                words.push_back(word);
            else if (std::find(allowed.begin(), allowed.end(), name) != allowed.end())
                settings[name] = word.substr(at + 1);
            else
                throw std::runtime_error("Unknown setting " + word);
        }
    }
    bool has(const char *name) const { return settings.count(name); }
    std::string text(const char *name) const { return has(name) ? settings.at(name) : ""; }
    int number(const char *name, int standard) const {
        return has(name) ? std::stoi(settings.at(name)) : standard;
    }
};

// Each takes its own name as argv[0]. Failures throw or return nonzero.
int commandView(int argc, char **argv);
int commandPlots(int argc, char **argv);
int commandSolve(int argc, char **argv);
int commandBomex(int argc, char **argv);
int commandClouds(int argc, char **argv);
int commandRender(int argc, char **argv);
int commandWeno(int argc, char **argv);
int commandConvert(int argc, char **argv);
int commandFaces(int argc, char **argv);
int commandResample(int argc, char **argv);
